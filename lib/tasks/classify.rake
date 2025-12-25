# frozen_string_literal: true

namespace :classify do
  desc "Test conversation classification with a real OpenAI API key"
  task test: :environment do
    api_key = ENV["OPENAI_API_KEY"]

    if api_key.nil? || api_key.empty?
      puts "ERROR: Please provide an OpenAI API key"
      puts "Usage: OPENAI_API_KEY=your-key bundle exec rake classify:test"
      exit 1
    end

    puts "=" * 60
    puts "Testing Conversation Classification"
    puts "=" * 60

    # Load sample conversation
    fixture_path = Rails.root.join("spec/fixtures/conversations/sample_conversation.json")
    conversation = JSON.parse(File.read(fixture_path))

    puts "\n📧 Conversation: #{conversation['subject']}"
    puts "   Status: #{conversation['status']}"
    puts "   Tags: #{conversation['tags'].map { |t| t['tag'] }.join(', ')}"
    puts "   Threads: #{conversation['_embedded']['threads'].size}"

    # Classify
    puts "\n🤖 Calling OpenAI API..."
    classifier = HelpScout::ConversationClassifier.new

    start_time = Time.now
    result = classifier.classify(conversation)
    duration = Time.now - start_time

    puts "   Response received in #{duration.round(2)}s"

    puts "\n" + "=" * 60
    puts "Classification Result"
    puts "=" * 60
    puts "\n🏷️  Priority Tag: #{result[:priority_tag]}"
    puts "➕ Enhancers to Add: #{result[:enhancer_tags_to_add].empty? ? 'None' : result[:enhancer_tags_to_add].join(', ')}"
    puts "➖ Enhancers to Remove: #{result[:enhancer_tags_to_remove].empty? ? 'None' : result[:enhancer_tags_to_remove].join(', ')}"
    puts "📊 Confidence: #{(result[:confidence] * 100).round(1)}%"
    puts "\n📋 Notes:"
    puts "   #{result[:notes]}"

    puts "\n✅ Classification test completed successfully!"
  end

  desc "Verify LLM classification against 5 test scenarios with expected outcomes"
  task verify: :environment do
    api_key = ENV["OPENAI_API_KEY"]

    if api_key.nil? || api_key.empty?
      puts "ERROR: Please provide an OpenAI API key"
      puts "Usage: OPENAI_API_KEY=your-key bundle exec rake classify:verify"
      exit 1
    end

    scenarios = ClassifyScenarios.all
    classifier = HelpScout::ConversationClassifier.new

    puts "=" * 70
    puts "LLM Classification Verification - #{scenarios.size} Scenarios"
    puts "=" * 70

    results = { passed: 0, failed: 0 }
    failures = []

    scenarios.each_with_index do |scenario, idx|
      print "\n#{idx + 1}. #{scenario[:name]}... "

      start_time = Time.now
      result = classifier.classify(scenario[:conversation])
      duration = Time.now - start_time

      validation = validate_result(result, scenario[:expected])

      if validation[:passed]
        puts "✅ PASS (#{duration.round(2)}s)"
        results[:passed] += 1
      else
        puts "❌ FAIL (#{duration.round(2)}s)"
        results[:failed] += 1
        failures << {
          scenario: scenario[:name],
          errors: validation[:errors],
          expected: scenario[:expected],
          actual: result
        }
      end

      # Brief result summary
      puts "   Priority: #{result[:priority_tag]}"
      puts "   Add: #{result[:enhancer_tags_to_add].empty? ? 'None' : result[:enhancer_tags_to_add].join(', ')}"
      puts "   Remove: #{result[:enhancer_tags_to_remove].empty? ? 'None' : result[:enhancer_tags_to_remove].join(', ')}"
      puts "   Confidence: #{(result[:confidence] * 100).round(0)}%"
      puts "   Notes: #{result[:notes]&.truncate(120)}"
    end

    # Summary
    puts "\n" + "=" * 70
    puts "Summary: #{results[:passed]}/#{scenarios.size} passed, #{results[:failed]} failed"
    puts "=" * 70

    if failures.any?
      puts "\n❌ FAILURES:"
      failures.each do |f|
        puts "\n  #{f[:scenario]}:"
        f[:errors].each { |e| puts "    - #{e}" }
        puts "    Expected priority: #{f[:expected][:priority_tag]}"
        puts "    Actual priority: #{f[:actual][:priority_tag]}"
      end
      exit 1
    else
      puts "\n✅ All scenarios passed!"
    end
  end

  def validate_result(result, expected)
    errors = []

    # Check priority tag
    if expected[:priority_tag]
      unless result[:priority_tag] == expected[:priority_tag]
        errors << "Priority mismatch: expected '#{expected[:priority_tag]}', got '#{result[:priority_tag]}'"
      end
    end

    # Check acceptable priority tags (any of these is OK)
    if expected[:priority_tag_any_of]
      unless expected[:priority_tag_any_of].include?(result[:priority_tag])
        errors << "Priority not in acceptable set: expected one of #{expected[:priority_tag_any_of]}, got '#{result[:priority_tag]}'"
      end
    end

    # Check required enhancers to add
    if expected[:must_add_enhancers]
      missing = expected[:must_add_enhancers] - result[:enhancer_tags_to_add]
      if missing.any?
        errors << "Missing required enhancers to add: #{missing.join(', ')}"
      end
    end

    # Check required enhancers to remove
    if expected[:must_remove_enhancers]
      missing = expected[:must_remove_enhancers] - result[:enhancer_tags_to_remove]
      if missing.any?
        errors << "Missing required enhancers to remove: #{missing.join(', ')}"
      end
    end

    # Check enhancers that must NOT be added
    if expected[:must_not_add_enhancers]
      wrongly_added = expected[:must_not_add_enhancers] & result[:enhancer_tags_to_add]
      if wrongly_added.any?
        errors << "Should not have added: #{wrongly_added.join(', ')}"
      end
    end

    { passed: errors.empty?, errors: errors }
  end
end

# Test scenarios with synthetic conversations and expected classifications
module ClassifyScenarios
  module_function

  def all
    [
      incorporation_presales_with_deadline,
      legal_crisis_urgent,
      simple_quick_question,
      poor_fit_llc_wrong_state,
      customer_calms_down
    ]
  end

  # Scenario 1: Standard incorporation pre-sales with investor deadline
  # Customer hasn't incorporated yet, so this is pre-sales (priority 5), not a crisis (priority 1)
  def incorporation_presales_with_deadline
    {
      name: "Incorporation pre-sales with investor deadline",
      conversation: build_conversation(
        subject: "Question about Delaware C-Corp for our startup",
        threads: [
          customer_message(
            "Hi! I'm considering starting a tech startup and thinking about incorporating as a Delaware C-Corp. " \
            "We might be raising a seed round in a few months. " \
            "Can you help me understand what I need to do to get started? No rush, just exploring options."
          )
        ]
      ),
      expected: {
        # This is clearly pre-sales, not urgent
        priority_tag: "priority 5 incorporation pre-sales",
        must_not_add_enhancers: ["priority enhancer time sensitive", "priority enhancer customer worried"]
      }
    }
  end

  # Scenario 2: Legal crisis - customer worried about deadline
  def legal_crisis_urgent
    {
      name: "Legal crisis with worried customer",
      conversation: build_conversation(
        subject: "URGENT: Delaware franchise tax overdue!!",
        threads: [
          customer_message(
            "HELP! I just realized our Delaware franchise tax was due last month and we never paid it! " \
            "I'm panicking - are we going to lose our corporation?? What happens now? " \
            "Our board meeting is tomorrow and I need to tell them something. Please respond ASAP!!!"
          )
        ]
      ),
      expected: {
        priority_tag: "priority 1 current / impending legal crisis",
        must_add_enhancers: ["priority enhancer customer worried", "priority enhancer time sensitive"]
      }
    }
  end

  # Scenario 3: Simple quick question - one-liner status check
  def simple_quick_question
    {
      name: "Simple status question",
      conversation: build_conversation(
        subject: "Status of my incorporation?",
        threads: [
          customer_message(
            "Hi, just checking - has my Delaware C-Corp been filed yet? Order #12345. Thanks!"
          )
        ]
      ),
      expected: {
        # Either general support or gating incorporation - both are reasonable
        priority_tag_any_of: ["priority 8 general", "priority 3 gating incorporation"],
        # Super quick is nice to have but not required - LLM may not add it
        must_not_add_enhancers: ["priority enhancer customer worried", "priority enhancer time sensitive"]
      }
    }
  end

  # Scenario 4: Poor fit - LLC in unsupported state (Clerky only does Delaware C-corps)
  def poor_fit_llc_wrong_state
    {
      name: "Poor fit - Texas LLC request",
      conversation: build_conversation(
        subject: "Texas LLC formation",
        threads: [
          customer_message(
            "Hi, I want to form a Texas LLC for my local restaurant business. " \
            "We'll only operate in Texas and have no plans to seek outside investment. " \
            "I definitely don't want a Delaware C-corp - just a simple Texas LLC. " \
            "Can you help with Texas LLC formation?"
          )
        ]
      ),
      expected: {
        # Clerky cannot help with Texas LLCs - this is a poor fit
        priority_tag: "priority 10 poor fit pre-sales",
        must_not_add_enhancers: ["priority enhancer time sensitive", "priority enhancer customer worried"]
      }
    }
  end

  # Scenario 5: Customer calms down - the "customer worried" enhancer should no longer be active
  # Since the customer explicitly says they're no longer worried, active_enhancer_tags should be empty
  def customer_calms_down
    {
      name: "Customer calms down after initial panic",
      conversation: build_conversation(
        subject: "Problem with my documents",
        tags: [{ "tag" => "priority enhancer customer worried" }],
        threads: [
          customer_message(
            "OMG I think there's a huge problem with my incorporation docs!! " \
            "The address looks wrong and I'm freaking out! This is urgent!!",
            created_at: "2025-12-24T10:00:00Z"
          ),
          agent_reply(
            "Hi! No worries - I looked at your documents and everything is correct. " \
            "The address shown is our registered agent's address, which is normal. " \
            "Your company's principal address is listed correctly on page 2.",
            created_at: "2025-12-24T11:00:00Z"
          ),
          customer_message(
            "Oh perfect, I see it now! I'm not worried anymore - that makes total sense. " \
            "Thanks so much for the quick clarification. All good here, no more concerns!",
            created_at: "2025-12-24T12:00:00Z"
          )
        ]
      ),
      expected: {
        priority_tag_any_of: ["priority 8 general", "priority 9 courtesy mistake/change assistance"],
        # The customer explicitly said they're not worried anymore, so this enhancer should be REMOVED
        must_remove_enhancers: ["priority enhancer customer worried"],
        must_not_add_enhancers: ["priority enhancer customer worried"]
      }
    }
  end

  # Helper methods to build conversation structures

  def build_conversation(subject:, threads:, tags: [], status: "active")
    {
      "id" => rand(100_000..999_999),
      "subject" => subject,
      "status" => status,
      "type" => "email",
      "tags" => tags,
      "_embedded" => {
        "threads" => threads
      }
    }
  end

  def customer_message(body, created_at: Time.now.iso8601)
    {
      "id" => rand(100_000..999_999),
      "type" => "customer",
      "body" => "<p>#{body}</p>",
      "createdAt" => created_at,
      "source" => { "via" => "customer" }
    }
  end

  def agent_reply(body, created_at: Time.now.iso8601)
    {
      "id" => rand(100_000..999_999),
      "type" => "message",
      "body" => "<p>#{body}</p>",
      "createdAt" => created_at,
      "source" => { "via" => "user" }
    }
  end
end
