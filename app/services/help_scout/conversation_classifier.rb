# frozen_string_literal: true

module HelpScout
  class ConversationClassifier
    class ClassificationError < StandardError; end
    class ParseError < StandardError; end

    include TagConstants
    include ClassificationPrompt

    MAX_THREAD_CONTENT_LENGTH = 8000
    MAX_THREADS_TO_INCLUDE = 20
    REQUIRED_RESPONSE_KEYS = %i[priority_tag active_enhancer_tags].freeze

    # @param conversation [Hash] Help Scout conversation data (supports string/symbol keys)
    # @param current_time [Time] Reference time for evaluating deadlines (defaults to Time.current)
    # @return [Hash] Classification result with :priority_tag, :enhancer_tags_to_add, :enhancer_tags_to_remove, :confidence, :notes
    def classify(conversation, current_time: Time.current)
      # Normalize to symbol keys at entry point for consistent hash access throughout
      conversation = conversation.deep_symbolize_keys

      system_prompt = format(SYSTEM_TEMPLATE,
                             priority_tags: formatted_priority_tags,
                             enhancer_tags: formatted_enhancer_tags)

      # DEFENSIVE: Help Scout API returns threads in different locations depending on embed param
      threads = conversation.dig(:_embedded, :threads) || conversation[:threads] || []
      current_tags = extract_current_enhancer_tags(conversation[:tags])

      user_prompt = format(USER_TEMPLATE,
             current_time: current_time.utc.strftime("%Y-%m-%d %H:%M UTC (%A)"),
             subject: conversation[:subject],
             status: conversation[:status],
             # DEFENSIVE: Help Scout API: :type field (channel) may be missing on some older conversations
             channel: conversation[:type] || "email",
             current_tags: format_current_tags(conversation[:tags]),
             threads: format_threads(threads, conversation[:type] || "email"))

      messages = [
        { role: "system", content: system_prompt },
        { role: "user", content: user_prompt }
      ]

      raw_response = Ai::Agents::OpenAiChatAgent.new.chat_json(messages)
      parse_response(raw_response, current_tags)
    rescue Ai::Agents::OpenAiChatAgent::AgentError, ParseError => e
      # DEFENSIVE: LLM failures should not crash the webhook.
      Rails.logger.warn("[ConversationClassifier] Classification failed: #{e.message}")
      {
        priority_tag: nil,
        enhancer_tags_to_add: [],
        enhancer_tags_to_remove: [],
        confidence: 0.0,
        notes: "Fallback: classification could not be completed"
      }
    end

    private

    # DEFENSIVE: Help Scout API returns tags as an array of either:
    # - Hash objects with { tag: "name", id: 123, color: "..." }
    # - Or sometimes just strings (depending on API endpoint used)
    def format_current_tags(tags)
      return "None" if tags.nil? || tags.empty?

      tags.map { |tag| tag.is_a?(Hash) ? (tag[:tag] || tag.to_s) : tag.to_s }.join(", ")
    end

    # Extract current enhancer tags from conversation tags (for diff computation)
    # DEFENSIVE: Help Scout API returns tags in mixed formats (see format_current_tags).
    # We only extract enhancer tags that we manage (excludes deterministic ones like "1+ day old"
    # which are computed automatically, not managed by LLM)
    def extract_current_enhancer_tags(tags)
      return [] if tags.nil? || tags.empty?

      tags.filter_map do |tag|
        tag_name = tag.is_a?(Hash) ? tag[:tag] : tag.to_s
        canonical = canonical_enhancer_tag(tag_name)
        # Only include non-deterministic enhancers (we manage those separately)
        canonical unless canonical.nil? || DETERMINISTIC_ENHANCERS.include?(canonical)
      end.uniq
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
      # DEFENSIVE: Help Scout API inconsistency: some endpoints use camelCase (:createdAt),
      # others use snake_case (:created_at). Check both, fallback to "Unknown time"
      timestamp = thread[:createdAt] || thread[:created_at] || "Unknown time"
      body = truncate_body(extract_body(thread))

      "#{sender_type} (#{direction}) | #{channel} | #{timestamp}\n#{body}"
    end

    def determine_sender_type(thread)
      case thread[:type]
      when "customer" then "Customer"
      when "message", "reply" then "Agent"
      when "note" then "Internal Note"
      else "Unknown"
      end
    end

    def determine_direction(thread)
      via = thread.dig(:source, :via)
      return "IN" if via == "customer"
      return "OUT" if via == "user"

      case thread[:type]
      when "customer" then "IN"
      when "message", "reply", "note" then "OUT"
      else "IN"
      end
    end

    def extract_body(thread)
      # DEFENSIVE: Help Scout API guarantees :body field, but it may be nil in edge cases
      body = thread[:body] || ""
      body.gsub(/<[^>]+>/, " ").gsub(/\s+/, " ").strip
    end

    def truncate_body(body)
      return body if body.length <= MAX_THREAD_CONTENT_LENGTH

      body[0, MAX_THREAD_CONTENT_LENGTH] + "... [truncated]"
    end

    def parse_response(raw_response, current_enhancer_tags)
      cleaned = clean_response(raw_response)
      parsed = JSON.parse(cleaned, symbolize_names: true)

      validate_response_structure(parsed)

      priority_tag = validate_priority_tag(parsed[:priority_tag])
      active_enhancers = validate_enhancer_tags(parsed[:active_enhancer_tags])
      # DEFENSIVE: LLM may return confidence as string, non-numeric, or out of range
      confidence = parsed[:confidence]&.to_f&.clamp(0.0, 1.0) || 0.0
      # DEFENSIVE: LLM notes may be excessively long or contain unexpected characters
      sanitized_notes = parsed[:notes]&.to_s&.strip&.slice(0, 500)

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
      # DEFENSIVE: LLM often wraps JSON in markdown code fences (```json ... ```) despite
      # explicit instructions not to. Strip these before parsing.
      cleaned.gsub(/\A```(?:json)?\s*/, "").gsub(/\s*```\z/, "").strip
    end

    def validate_response_structure(parsed)
      raise ParseError, "Response must be a JSON object with required keys" unless parsed.is_a?(Hash)

      missing = REQUIRED_RESPONSE_KEYS - parsed.keys
      raise ParseError, "Missing required keys: #{missing.map(&:to_s).join(', ')}" unless missing.empty?
    end

    def validate_priority_tag(tag)
      raise ParseError, "priority_tag cannot be empty" if tag.nil? || tag.to_s.strip.empty?

      canonical = canonical_priority_tag(tag)

      # DEFENSIVE: LLM may hallucinate a priority tag not in our defined list.
      if canonical.nil?
        Rails.logger.warn("[ConversationClassifier] Unknown priority tag: #{tag.inspect}")
        return nil
      end

      canonical
    end

    def validate_enhancer_tags(tags)
      raise ParseError, "active_enhancer_tags must be an array" unless tags.is_a?(Array)

      valid_tags = []
      invalid_tags = []

      tags.each do |tag|
        next if tag.nil? || tag.to_s.strip.empty?

        canonical = canonical_enhancer_tag(tag)

        # DEFENSIVE: LLM may hallucinate enhancer tags or return deterministic ones
        # (like "1+ day old") that we compute separately. Filter out both cases.
        if canonical && !DETERMINISTIC_ENHANCERS.include?(canonical)
          valid_tags << canonical
        elsif canonical.nil?
          invalid_tags << tag
        end
      end

      # DEFENSIVE: LLM hallucinations logged but don't crash classification.
      # We silently drop invalid tags and proceed with valid ones.
      if invalid_tags.any?
        Rails.logger.warn("[ConversationClassifier] Dropped unknown enhancer tags: #{invalid_tags.inspect}")
      end

      valid_tags.uniq
    end
  end
end
