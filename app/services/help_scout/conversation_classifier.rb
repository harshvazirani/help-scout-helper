# frozen_string_literal: true

module HelpScout
  class ConversationClassifier
    class ClassificationError < StandardError; end
    class ParseError < StandardError; end

    include TagConstants
    include ClassificationPrompt
    include ::Logging

    MAX_THREAD_CONTENT_LENGTH = 8000 # well below context window while still giving enough detail for classification
    MAX_THREADS_TO_INCLUDE = 20 # give the model enough history without blowing up tokens on long tickets
    REQUIRED_RESPONSE_KEYS = %i[priority_tag active_enhancer_tags].freeze

    DIRECTION_MAPPING = {
      customer: "IN",
      user: "OUT",
      message: "OUT",
      reply: "OUT",
      note: "OUT"
    }.with_indifferent_access.freeze

    SENDER_TYPE_MAPPING = {
      customer: "Customer",
      message: "Agent",
      reply: "Agent",
      note: "Internal Note"
    }.with_indifferent_access.freeze

    # @param conversation [Hash] Help Scout conversation data (supports string/symbol keys)
    # @param current_time [Time] Reference time for evaluating deadlines (defaults to Time.current)
    # @return [Hash] Classification result with :priority_tag, :enhancer_tags_to_add, :enhancer_tags_to_remove, :confidence, :notes
    def classify(conversation, current_time: Time.current)
      conversation = normalize_conversation(conversation)

      system_prompt = format(SYSTEM_TEMPLATE,
                             priority_tags: formatted_priority_tags,
                             enhancer_tags: formatted_enhancer_tags)

      current_tags = conversation[:tags]&.join(", ").presence || "None"

      # DEFENSIVE: :type field could be missing on older conversations
      user_prompt = format(USER_TEMPLATE,
             current_time: current_time.utc.strftime("%Y-%m-%d %H:%M UTC (%A)"),
             subject: conversation[:subject],
             status: conversation[:status],
             channel: conversation[:type] || "email",
             current_tags: current_tags,
             threads: format_threads(conversation[:threads], conversation[:type] || "email"))

      messages = [{ role: "system", content: system_prompt }, { role: "user", content: user_prompt }]
      raw_response = ::Ai::Agents::OpenAiChatAgent.new.chat_json(messages)
      parse_response(raw_response, conversation[:tags])
    rescue Ai::Agents::OpenAiChatAgent::AgentError, ParseError => e
      # DEFENSIVE: LLM failures should not crash the webhook.
      log_message(:warn, "Classification failed: #{e.message}")
      {}
    end

    private

    def normalize_conversation(conversation)
      conversation.deep_transform_keys! do |key|
        if key.to_s.start_with?("_")
          # leave the keys starting with _ as they are
          key.to_sym
        else
          # DEFENSIVE: Help Scout API inconsistency: some endpoints use camelCase others use snake_case
          key.to_s.camelize(:lower).to_sym
        end
      rescue
        key
      end

      # DEFENSIVE: Help Scout API inconsistency: tags can be either array of hash objects or strings
      conversation[:tags] = conversation[:tags]&.map { |tag| tag.is_a?(Hash) ? tag[:tag] : tag.to_s } || []

      # DEFENSIVE: Help Scout API returns threads in different locations depending on embed param
      conversation[:threads] = conversation.dig(:_embedded, :threads) || conversation[:threads] || []
      conversation
    end

    def format_threads(threads, channel = "email")
      return "No messages" if threads.blank?

      threads.last(MAX_THREADS_TO_INCLUDE).map do |thread|
        sender_type = SENDER_TYPE_MAPPING[thread[:type]] || "Unknown"
        direction_key = thread.dig(:source, :via) || thread[:type]
        direction = DIRECTION_MAPPING[direction_key] || "IN"

        timestamp = thread[:createdAt] || "Unknown time"
        body = thread[:body] || ""
        body.gsub(/<[^>]+>/, " ").gsub(/\s+/, " ").strip
        body = body.length <= MAX_THREAD_CONTENT_LENGTH ? body : body[0, MAX_THREAD_CONTENT_LENGTH] + "... [truncated]"

        "#{sender_type} (#{direction}) | #{channel} | #{timestamp}\n#{body}"
      end.join("\n\n")
    end

    def parse_response(raw_response, current_tags)
      cleaned = raw_response&.to_s&.strip || ""
      # DEFENSIVE: LLM sometimes wraps JSON in markdown code fences despite explicit instructions not to.
      cleaned = cleaned.gsub(/\A```(?:json)?\s*/, "").gsub(/\s*```\z/, "").strip
      parsed = JSON.parse(cleaned, symbolize_names: true)

      raise ParseError, "Response must be a JSON object with required keys" unless parsed.is_a?(Hash)

      missing = REQUIRED_RESPONSE_KEYS - parsed.keys
      raise ParseError, "Missing required keys: #{missing.map(&:to_s).join(', ')}" unless missing.empty?

      priority_tag = validate_priority_tag(parsed[:priority_tag])
      priority_tag = DEFAULT_PRIORITY_TAG if priority_tag.blank?

      active_enhancers = validate_enhancer_tags(parsed[:active_enhancer_tags])
      confidence = parsed[:confidence]&.to_f&.clamp(0.0, 1.0) || 0.0 # DEFENSIVE against LLM response
      sanitized_notes = parsed[:notes]&.to_s&.strip&.slice(0, 500) # DEFENSIVE against LLM response

      current_enhancer_tags = current_tags&.filter_map do |tag|
        canonical = canonical_enhancer_tag(tag)
        # we manage deterministic enhancers separately
        canonical unless canonical.blank? || DETERMINISTIC_ENHANCERS.include?(canonical)
      end&.uniq || []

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

    def validate_priority_tag(tag)
      return nil if tag.blank?

      # DEFENSIVE: LLM may hallucinate a priority tag not in our defined list.
      canonical = canonical_priority_tag(tag)
      return canonical if canonical.present?

      log_message(:warn, "Unknown priority tag: #{tag.inspect}")
      nil
    end

    def validate_enhancer_tags(tags)
      raise ParseError, "active_enhancer_tags must be an array" unless tags.is_a?(Array)

      # DEFENSIVE: LLM may hallucinate enhancer tags or return deterministic ones
      valid, invalid = tags.reject(&:blank?).map { |t| [t, canonical_enhancer_tag(t)] }
                           .partition { |_, canonical| canonical.present? && !DETERMINISTIC_ENHANCERS.include?(canonical) }

      # DEFENSIVE: LLM hallucinations logged but don't crash classification.
      log_message(:warn, "Dropped unknown enhancer tags: #{invalid.map(&:first).inspect}") if invalid.any?

      valid.map { |_, canonical| canonical }.uniq
    end
  end
end
