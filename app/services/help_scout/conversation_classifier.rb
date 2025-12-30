# frozen_string_literal: true

module HelpScout
  class ConversationClassifier
    class ClassificationError < StandardError; end
    class ParseError < StandardError; end

    include TagConstants
    include ClassificationPrompt
    include ::Logging
    include ::Parsing

    MAX_THREAD_CONTENT_LENGTH = 8000 # well below context window while still giving enough detail
    MAX_THREADS_TO_INCLUDE = 20 # enough history without blowing up tokens on long tickets

    REQUIRED_KEYS = [:priority_tag, :active_enhancer_tags].freeze
    ENHANCERS_KEY = :active_enhancer_tags.freeze
    SENDER_TYPE_MAPPING = { customer: "Customer", user: "Agent" }.with_indifferent_access.freeze

    def classify(conversation)
      conversation = normalize_conversation(conversation)

      system_prompt = format(SYSTEM_TEMPLATE,
                             priority_tags: formatted_priority_tags,
                             enhancer_tags: formatted_llm_enhancer_tags)

      current_tags = conversation[:tags]&.join(", ").presence || "None"
      current_time = Time.current.utc.strftime("%Y-%m-%d %H:%M UTC (%A)")

      user_prompt = format(USER_TEMPLATE,
                           current_time: current_time,
                           subject: conversation[:subject],
                           channel: conversation[:type] || "email",
                           current_tags: current_tags,
                           threads: format_threads(conversation[:threads]))

      messages = [{ role: "system", content: system_prompt },
                  { role: "user", content: user_prompt }]

      raw_response = ::Ai::Agents::OpenAiChatAgent.new.chat_json(messages)

      parse_response(raw_response)
    rescue Ai::Agents::OpenAiChatAgent::AgentError, ParseError => e
      log_message(:error, "Classification failed: #{e.message}")
      raise ClassificationError, "Classification failed: #{e.message}"
    end

    private

    # Normalize conversation to handle Help Scout API inconsistencies
    def normalize_conversation(conversation)
      conversation.deep_transform_keys! { |key| key.to_s.underscore.to_sym rescue key }
      conversation[:tags] = Array(conversation[:tags]).map { |t| t.is_a?(Hash) ? t[:tag] : t.to_s }
      conversation[:threads] = conversation.dig(:_embedded, :threads) || conversation[:threads] || []
      conversation
    end

    def format_threads(threads)
      return "No messages" if threads.blank?

      threads.sort_by { |t| Time.parse(t[:created_at]) rescue Time.now.utc }
             .last(MAX_THREADS_TO_INCLUDE)
             .map { |thread| format_single_thread(thread) }
             .join("\n\n")
    end

    def format_single_thread(thread)
      sender = SENDER_TYPE_MAPPING[thread.dig(:source, :via)] || "Unknown"
      timestamp = thread[:created_at] || "Unknown time"
      # Remove HTML tags
      content = thread[:body].to_s.gsub(/<[^>]+>/, " ")
      body = content.squish.truncate(
        MAX_THREAD_CONTENT_LENGTH,
        separator: /\s/,
        omission: "... [truncated]"
      )

      "#{sender} | #{timestamp}\n#{body}"
    end

    # Handles malformed responses, invalid tags, and deterministic enhancers
    def parse_response(raw_response)
      cleaned = raw_response.to_s.gsub(/\A```(?:json)?|```\z/, "").strip
      payload = standardize_json(cleaned)

      missing_keys = REQUIRED_KEYS - payload.keys
      raise ParseError, "Missing required keys: #{missing_keys.join(', ')}" if missing_keys.any?
      raise ParseError, "#{ENHANCERS_KEY} must be an array" unless payload[ENHANCERS_KEY].is_a?(Array)

      enhancer_tags = payload[:active_enhancer_tags] || []
      enhancer_tags = enhancer_tags.map { |t| canonical_llm_enhancer_tag(t) }.compact.uniq
      priority_tag = canonical_priority_tag(payload[:priority_tag])

      {
        priority_tag: priority_tag || DEFAULT_PRIORITY_TAG,
        suggested_enhancers: enhancer_tags,
        confidence: payload[:confidence].to_f.clamp(0.0, 1.0),
        notes: payload[:notes].to_s.strip.truncate(500)
      }
    rescue JSON::ParserError => e
      raise ParseError, "LLM Response Validation Failed: #{e.message}"
    end
  end
end
