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
    puts "🔖 Enhancer Tags: #{result[:enhancer_tags].empty? ? 'None' : result[:enhancer_tags].join(', ')}"
    puts "📊 Confidence: #{(result[:confidence] * 100).round(1)}%"
    puts "\n📋 Notes:"
    puts "   #{result[:notes]}"

    puts "\n✅ Classification test completed successfully!"
  end

  desc "Test classification with fallback (won't raise errors)"
  task test_safe: :environment do
    api_key = ENV["OPENAI_API_KEY"]

    if api_key.nil? || api_key.empty?
      puts "ERROR: Please provide an OpenAI API key via OPENAI_API_KEY env var"
      exit 1
    end

    fixture_path = Rails.root.join("spec/fixtures/conversations/sample_conversation.json")
    conversation = JSON.parse(File.read(fixture_path))

    classifier = HelpScout::ConversationClassifier.new
    result = classifier.classify_with_fallback(conversation)

    puts "Priority: #{result[:priority_tag]}"
    puts "Enhancers: #{result[:enhancer_tags].join(', ')}"
    puts "Confidence: #{result[:confidence]}"
  end
end
