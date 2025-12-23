# frozen_string_literal: true

module HelpScout
  class ConversationClassifier
    class ClassificationError < StandardError; end
    class ParseError < StandardError; end

    # Thread formatting limits
    MAX_THREAD_CONTENT_LENGTH = 8000
    MAX_THREADS_TO_INCLUDE = 20

    # Response parsing
    REQUIRED_RESPONSE_KEYS = %w[priority_tag enhancer_tags].freeze

    def initialize(agent: nil, api_key: nil, model: nil)
      @agent = agent || build_default_agent(api_key: api_key, model: model)
      @tag_constants = HelpScout::TagConstants
    end

    # Classify a Help Scout conversation
    #
    # @param conversation [Hash] Help Scout conversation data (supports string/symbol keys)
    # @return [Hash] Classification result with :priority_tag, :enhancer_tags, :confidence, :notes
    # @raise [ClassificationError] on LLM failures
    def classify(conversation)
      raw_response = call_llm(conversation)
      parse_response(raw_response)
    rescue Ai::Agents::OpenAiChatAgent::AgentError => e
      raise ClassificationError, e.message
    end

    # Classify with safe fallback on any error
    #
    # @param conversation [Hash] Help Scout conversation data
    # @return [Hash] Classification result or fallback
    def classify_with_fallback(conversation)
      classify(conversation)
    rescue ClassificationError, ParseError => e
      Rails.logger.warn("[ConversationClassifier] Classification failed, using fallback: #{e.message}")
      fallback_response
    end

    # Returns a safe fallback response
    def fallback_response
      {
        priority_tag: @tag_constants::DEFAULT_PRIORITY_TAG,
        enhancer_tags: [],
        confidence: 0.0,
        notes: "Fallback: classification could not be completed"
      }
    end

    private

    # =========================================================================
    # LLM Interaction
    # =========================================================================

    def call_llm(conversation)
      messages = [
        { role: "system", content: build_system_prompt },
        { role: "user", content: build_user_prompt(conversation) }
      ]

      @agent.chat_json(messages)
    end

    def build_default_agent(api_key:, model:)
      options = {}
      options[:api_key] = api_key if api_key
      options[:model] = model if model

      Ai::Agents::OpenAiChatAgent.new(**options)
    end

    # =========================================================================
    # Prompt Building (delegates to ClassificationPrompt)
    # =========================================================================

    def build_system_prompt
      ClassificationPrompt.system_prompt(
        priority_tags: @tag_constants.formatted_priority_tags,
        enhancer_tags: @tag_constants.formatted_enhancer_tags
      )
    end

    def build_user_prompt(conversation)
      threads = extract_threads(conversation)

      ClassificationPrompt.user_prompt(
        subject: fetch_value(conversation, :subject),
        status: fetch_value(conversation, :status),
        channel: fetch_value(conversation, :type, "email"),
        current_tags: format_current_tags(fetch_value(conversation, :tags)),
        threads: format_threads(threads, fetch_value(conversation, :type, "email"))
      )
    end

    # =========================================================================
    # Conversation Data Extraction
    # =========================================================================

    def format_current_tags(tags)
      return "None" if tags.nil? || tags.empty?

      tags.map do |tag|
        tag.is_a?(Hash) ? (tag[:tag] || tag["tag"] || tag.to_s) : tag.to_s
      end.join(", ")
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

    def parse_response(raw_response)
      cleaned = clean_response(raw_response)
      parsed = JSON.parse(cleaned)

      validate_response_structure(parsed)

      {
        priority_tag: validate_priority_tag(parsed["priority_tag"]),
        enhancer_tags: validate_enhancer_tags(parsed["enhancer_tags"]),
        confidence: validate_confidence(parsed["confidence"]),
        notes: sanitize_notes(parsed["notes"])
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

      canonical = @tag_constants.canonical_priority_tag(tag)

      if canonical.nil?
        Rails.logger.warn("[ConversationClassifier] Unknown priority tag: #{tag.inspect}, using default")
        return @tag_constants::DEFAULT_PRIORITY_TAG
      end

      canonical
    end

    def validate_enhancer_tags(tags)
      raise ParseError, "enhancer_tags must be an array" unless tags.is_a?(Array)

      valid_tags = []
      invalid_tags = []

      tags.each do |tag|
        next if tag.nil? || tag.to_s.strip.empty?

        canonical = @tag_constants.canonical_enhancer_tag(tag)

        if canonical && !@tag_constants::DETERMINISTIC_ENHANCERS.include?(canonical)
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

    def validate_confidence(confidence)
      return 0.0 if confidence.nil?

      confidence.to_f.clamp(0.0, 1.0)
    end

    def sanitize_notes(notes)
      return nil if notes.nil?

      notes.to_s.strip.slice(0, 500)
    end
  end
end
