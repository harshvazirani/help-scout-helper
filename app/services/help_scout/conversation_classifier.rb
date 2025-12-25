# frozen_string_literal: true

module HelpScout
  class ConversationClassifier
    class ClassificationError < StandardError; end
    class ParseError < StandardError; end

    MAX_THREAD_CONTENT_LENGTH = 8000
    MAX_THREADS_TO_INCLUDE = 20
    REQUIRED_RESPONSE_KEYS = %w[priority_tag active_enhancer_tags].freeze

    # @param conversation [Hash] Help Scout conversation data (supports string/symbol keys)
    # @param current_time [Time] Reference time for evaluating deadlines (defaults to Time.current)
    # @return [Hash] Classification result with :priority_tag, :enhancer_tags_to_add, :enhancer_tags_to_remove, :confidence, :notes
    # Fallback to default classification on LLM failures
    def classify(conversation, current_time: Time.current)
      system_prompt = format(ClassificationPrompt::SYSTEM_TEMPLATE,
                             priority_tags: TagConstants.formatted_priority_tags,
                             enhancer_tags: TagConstants.formatted_enhancer_tags)

      threads = extract_threads(conversation)
      current_tags = extract_current_enhancer_tags(fetch_value(conversation, :tags))

      user_prompt = format(ClassificationPrompt::USER_TEMPLATE,
             current_time: current_time.utc.strftime("%Y-%m-%d %H:%M UTC (%A)"),
             subject: fetch_value(conversation, :subject),
             status: fetch_value(conversation, :status),
             channel: fetch_value(conversation, :type, "email"),
             current_tags: format_current_tags(fetch_value(conversation, :tags)),
             threads: format_threads(threads, fetch_value(conversation, :type, "email")))

      messages = [
        { role: "system", content: system_prompt },
        { role: "user", content: user_prompt }
      ]

      raw_response = Ai::Agents::OpenAiChatAgent.new.chat_json(messages)
      parse_response(raw_response, current_tags)
    rescue Ai::Agents::OpenAiChatAgent::AgentError, ParseError => e
      Rails.logger.warn("[ConversationClassifier] Classification failed, using fallback: #{e.message}")
      {
        priority_tag: HelpScout::TagConstants::DEFAULT_PRIORITY_TAG,
        enhancer_tags_to_add: [],
        enhancer_tags_to_remove: [],
        confidence: 0.0,
        notes: "Fallback: classification could not be completed"
      }
    end

    private

    # =========================================================================
    # Conversation Data Extraction
    # =========================================================================

    def format_current_tags(tags)
      return "None" if tags.nil? || tags.empty?

      tags.map do |tag|
        tag.is_a?(Hash) ? (tag[:tag] || tag["tag"] || tag.to_s) : tag.to_s
      end.join(", ")
    end

    # Extract current enhancer tags from conversation tags (for diff computation)
    def extract_current_enhancer_tags(tags)
      return [] if tags.nil? || tags.empty?

      tags.filter_map do |tag|
        tag_name = tag.is_a?(Hash) ? (tag[:tag] || tag["tag"]) : tag.to_s
        canonical = HelpScout::TagConstants.canonical_enhancer_tag(tag_name)
        # Only include non-deterministic enhancers (we manage those separately)
        canonical unless canonical.nil? || HelpScout::TagConstants::DETERMINISTIC_ENHANCERS.include?(canonical)
      end.uniq
    end

    def extract_threads(conversation)
      embedded = fetch_value(conversation, :_embedded)
      return fetch_value(embedded, :threads, []) if embedded

      fetch_value(conversation, :threads, [])
    end

    def format_threads(threads, channel = "email")
      return "No messages" if threads.nil? || threads.empty?

      threads.last(MAX_THREADS_TO_INCLUDE).map do |thread|
        format_thread(thread, channel)
      end.join("\n\n")
    end

    def format_thread(thread, channel)
      sender_type = determine_sender_type(thread)
      direction = determine_direction(thread)
      timestamp = fetch_value(thread, :createdAt) || fetch_value(thread, :created_at) || "Unknown time"
      body = truncate_body(extract_body(thread))

      "#{sender_type} (#{direction}) | #{channel} | #{timestamp}\n#{body}"
    end

    def determine_sender_type(thread)
      case fetch_value(thread, :type)
      when "customer" then "Customer"
      when "message", "reply" then "Agent"
      when "note" then "Internal Note"
      else "Unknown"
      end
    end

    def determine_direction(thread)
      source = fetch_value(thread, :source)
      if source
        via = fetch_value(source, :via)
        return "IN" if via == "customer"
        return "OUT" if via == "user"
      end

      case fetch_value(thread, :type)
      when "customer" then "IN"
      when "message", "reply", "note" then "OUT"
      else "IN"
      end
    end

    def extract_body(thread)
      body = fetch_value(thread, :body, "")
      body.gsub(/<[^>]+>/, " ").gsub(/\s+/, " ").strip
    end

    def truncate_body(body)
      return body if body.length <= MAX_THREAD_CONTENT_LENGTH

      body[0, MAX_THREAD_CONTENT_LENGTH] + "... [truncated]"
    end

    def fetch_value(hash, key, default = nil)
      return default unless hash.is_a?(Hash)

      hash[key.to_sym] || hash[key.to_s] || default
    end

    # =========================================================================
    # Response Parsing
    # =========================================================================

    def parse_response(raw_response, current_enhancer_tags)
      cleaned = clean_response(raw_response)
      parsed = JSON.parse(cleaned)

      validate_response_structure(parsed)

      priority_tag = validate_priority_tag(parsed["priority_tag"])
      active_enhancers = validate_enhancer_tags(parsed["active_enhancer_tags"])
      confidence = parsed["confidence"]&.to_f&.clamp(0.0, 1.0) || 0.0
      sanitized_notes = parsed["notes"]&.to_s&.strip&.slice(0, 500)

      # Compute diff: Ruby handles this reliably (LLMs are bad at diffing)
      tags_to_add = active_enhancers - current_enhancer_tags
      tags_to_remove = current_enhancer_tags - active_enhancers

      {
        priority_tag: priority_tag,
        enhancer_tags_to_add: tags_to_add,
        enhancer_tags_to_remove: tags_to_remove,
        confidence: confidence,
        notes: sanitized_notes
      }
    rescue JSON::ParserError => e
      raise ParseError, "Invalid JSON: #{e.message}"
    end

    def clean_response(raw_string)
      return "" if raw_string.nil?

      cleaned = raw_string.to_s.strip
      cleaned.gsub(/\A```(?:json)?\s*/, "").gsub(/\s*```\z/, "").strip
    end

    def validate_response_structure(parsed)
      raise ParseError, "Response must be a JSON object" unless parsed.is_a?(Hash)

      missing = REQUIRED_RESPONSE_KEYS - parsed.keys
      raise ParseError, "Missing required keys: #{missing.join(', ')}" unless missing.empty?
    end

    def validate_priority_tag(tag)
      raise ParseError, "priority_tag cannot be empty" if tag.nil? || tag.to_s.strip.empty?

      canonical = HelpScout::TagConstants.canonical_priority_tag(tag)

      if canonical.nil?
        Rails.logger.warn("[ConversationClassifier] Unknown priority tag: #{tag.inspect}, using default")
        return HelpScout::TagConstants::DEFAULT_PRIORITY_TAG
      end

      canonical
    end

    def validate_enhancer_tags(tags)
      raise ParseError, "active_enhancer_tags must be an array" unless tags.is_a?(Array)

      valid_tags = []
      invalid_tags = []

      tags.each do |tag|
        next if tag.nil? || tag.to_s.strip.empty?

        canonical = HelpScout::TagConstants.canonical_enhancer_tag(tag)

        if canonical && !HelpScout::TagConstants::DETERMINISTIC_ENHANCERS.include?(canonical)
          valid_tags << canonical
        elsif canonical.nil?
          invalid_tags << tag
        end
      end

      if invalid_tags.any?
        Rails.logger.warn("[ConversationClassifier] Dropped unknown enhancer tags: #{invalid_tags.inspect}")
      end

      valid_tags.uniq
    end
  end
end
