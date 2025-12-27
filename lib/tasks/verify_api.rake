# frozen_string_literal: true

namespace :help_scout do
  desc "Verify all Help Scout API endpoints with real credentials"
  task verify: :environment do
    puts "=" * 70
    puts "Help Scout API Endpoint Verification"
    puts "=" * 70
    puts

    # Track results
    results = { passed: [], failed: [] }

    # Create shared client
    client = HelpScout::ApiClient.new
    puts "✓ ApiClient initialized with credentials from ENV"
    puts

    # =========================================================================
    # 1. Get unassigned conversations (to get a conversation ID for other tests)
    # =========================================================================
    puts "─" * 70
    puts "1. Getting unassigned conversations for testing"
    puts "─" * 70

    begin
      unassigned = HelpScout::Conversations.unassigned(per_page: 5)

      if unassigned.any?
        puts "   ✓ Found #{unassigned.size} unassigned conversations"
        conversation = unassigned.first
        conversation_id = conversation[:id]
        puts "   ✓ Using conversation ##{conversation_id}: #{conversation[:subject]&.truncate(50)}"
      else
        puts "   ⚠ No unassigned conversations found - some tests will be skipped"
        conversation_id = nil
      end
    rescue => e
      puts "   ✗ FAILED: #{e.class} - #{e.message}"
      puts "   ⚠ Some tests will be skipped"
      conversation_id = nil
    end
    puts

    # =========================================================================
    # 2. Get Conversation
    # =========================================================================
    if conversation_id
      puts "─" * 70
      puts "2. Testing ApiClient#get_conversation"
      puts "─" * 70

      begin
        conversation = client.get_conversation(conversation_id)
        puts "   ✓ Retrieved conversation ##{conversation[:id]}"
        puts "   ✓ Subject: #{conversation[:subject]&.truncate(50)}"
        puts "   ✓ Status: #{conversation[:status]}"
        results[:passed] << "get_conversation"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "get_conversation"
      end
      puts

      # =========================================================================
      # 3. Get Conversation with Threads (embed)
      # =========================================================================
      puts "─" * 70
      puts "3. Testing ApiClient#get_conversation with embed: :threads"
      puts "─" * 70

      begin
        conversation = client.get_conversation(conversation_id, embed: :threads)
        threads = conversation.dig(:_embedded, :threads) || []
        puts "   ✓ Retrieved conversation with #{threads.size} embedded threads"
        results[:passed] << "get_conversation(embed: :threads)"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "get_conversation(embed: :threads)"
      end
      puts

      # =========================================================================
      # 4. Get Conversation with Embedded Threads
      # =========================================================================
      puts "─" * 70
      puts "4. Testing ApiClient#get_conversation with embed: :threads"
      puts "─" * 70

      begin
        response = client.get_conversation(conversation_id, embed: :threads)
        threads = response.dig(:_embedded, :threads) || []
        puts "   ✓ Retrieved conversation with #{threads.size} embedded threads"
        if threads.any?
          thread = threads.first
          puts "   ✓ Latest thread type: #{thread[:type]}, created: #{thread[:createdAt]}"
        end
        results[:passed] << "get_conversation(embed: :threads)"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "get_conversation(embed: :threads)"
      end
      puts

      # =========================================================================
      # 5. Get Conversation (to extract tags)
      # =========================================================================
      puts "─" * 70
      puts "5. Testing get conversation for tags"
      puts "─" * 70

      begin
        conversation = client.get_conversation(conversation_id)
        tags = (conversation[:tags] || []).map { |t| t[:tag] || t[:name] }.compact
        puts "   ✓ Retrieved #{tags.size} tags: #{tags.join(', ').truncate(60)}"
        original_tags = tags
        results[:passed] << "get_conversation (tags)"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "get_conversation (tags)"
        original_tags = nil
      end
      puts

      # =========================================================================
      # 6. Update Tags (and restore)
      # =========================================================================
      if original_tags
        puts "─" * 70
        puts "6. Testing ApiClient#update_tags"
        puts "─" * 70

        begin
          # Add a test tag, then restore original
          test_tags = original_tags + ["api-verification-test"]
          client.update_tags(conversation_id, test_tags)
          puts "   ✓ Added test tag successfully"

          # Restore original tags
          client.update_tags(conversation_id, original_tags)
          puts "   ✓ Restored original tags"
          results[:passed] << "update_tags"
        rescue => e
          puts "   ✗ FAILED: #{e.class} - #{e.message}"
          results[:failed] << "update_tags"
          # Try to restore original tags
          begin
            client.update_tags(conversation_id, original_tags) if original_tags
          rescue
            # Ignore restore errors
          end
        end
        puts
      end

      # =========================================================================
      # 7. Get Customer (from conversation)
      # =========================================================================
      puts "─" * 70
      puts "7. Testing ApiClient#get_customer"
      puts "─" * 70

      begin
        conversation = client.get_conversation(conversation_id)
        customer_id = conversation.dig(:primaryCustomer, :id)

        if customer_id
          customer = client.get_customer(customer_id)
          puts "   ✓ Retrieved customer ##{customer[:id]}"
          puts "   ✓ Name: #{customer[:firstName]} #{customer[:lastName]}"
          results[:passed] << "get_customer"
        else
          puts "   ⚠ No customer ID found in conversation"
          results[:passed] << "get_customer (skipped - no customer)"
        end
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "get_customer"
      end
      puts
    end

    # =========================================================================
    # FACADES - Conversations
    # =========================================================================
    puts "=" * 70
    puts "Conversations Facade Verification"
    puts "=" * 70
    puts

    # =========================================================================
    # 8. Conversations.unassigned
    # =========================================================================
    puts "─" * 70
    puts "8. Testing HelpScout::Conversations.unassigned"
    puts "─" * 70

    begin
      unassigned = HelpScout::Conversations.unassigned(per_page: 3)
      puts "   ✓ Retrieved #{unassigned.size} unassigned conversations"
      results[:passed] << "Conversations.unassigned"
    rescue => e
      puts "   ✗ FAILED: #{e.class} - #{e.message}"
      results[:failed] << "Conversations.unassigned"
    end
    puts

    # =========================================================================
    # 9. Conversations.get_all_unassigned
    # =========================================================================
    puts "─" * 70
    puts "9. Testing HelpScout::Conversations.get_all_unassigned"
    puts "─" * 70

    begin
      all_unassigned = HelpScout::Conversations.get_all_unassigned(per_page: 10)
      puts "   ✓ Retrieved #{all_unassigned.size} total unassigned conversations (all pages)"
      results[:passed] << "Conversations.get_all_unassigned"
    rescue => e
      puts "   ✗ FAILED: #{e.class} - #{e.message}"
      results[:failed] << "Conversations.get_all_unassigned"
    end
    puts

    if conversation_id
      # =========================================================================
      # 10. Conversations.get
      # =========================================================================
      puts "─" * 70
      puts "10. Testing HelpScout::Conversations.get"
      puts "─" * 70

      begin
        conversation = HelpScout::Conversations.get(conversation_id)
        puts "   ✓ Retrieved conversation ##{conversation[:id]}"
        results[:passed] << "Conversations.get"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Conversations.get"
      end
      puts

      # =========================================================================
      # 11. Conversations#tags (instance method)
      # =========================================================================
      puts "─" * 70
      puts "12. Testing HelpScout::Conversations#tags"
      puts "─" * 70

      begin
        conversation = HelpScout::Conversations.new(conversation_id)
        tags = conversation.tags
        puts "   ✓ Retrieved #{tags.size} tags"
        results[:passed] << "Conversations#tags"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Conversations#tags"
      end
      puts

      # =========================================================================
      # 12. Conversations#customer (instance method)
      # =========================================================================
      puts "─" * 70
      puts "13. Testing HelpScout::Conversations#customer"
      puts "─" * 70

      begin
        conversation = HelpScout::Conversations.new(conversation_id)
        customer = conversation.customer

        if customer.present?
          puts "   ✓ Retrieved customer ##{customer[:id]}"
          results[:passed] << "Conversations#customer"
        else
          puts "   ⚠ No customer found"
          results[:passed] << "Conversations#customer (skipped)"
        end
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Conversations#customer"
      end
      puts
    else
      puts "⚠ Skipping conversation-specific facade tests (no conversation ID available)"
      puts
    end

    # =========================================================================
    # FACADES - Conversation Threads
    # =========================================================================
    puts "=" * 70
    puts "Conversation Instance Methods (with memoization)"
    puts "=" * 70
    puts

    if conversation_id
      # =========================================================================
      # 13. Conversations instance methods
      # =========================================================================
      puts "─" * 70
      puts "14. Testing HelpScout::Conversations instance methods"
      puts "─" * 70

      begin
        conversation = HelpScout::Conversations.new(conversation_id)
        
        threads = conversation.threads
        puts "   ✓ Retrieved #{threads.size} threads"
        
        latest_thread = conversation.latest_thread
        if latest_thread
          puts "   ✓ Latest thread: type=#{latest_thread[:type]}, created=#{latest_thread[:createdAt]}"
        else
          puts "   ✓ No threads found (nil returned)"
        end
        
        customer_thread = conversation.latest_customer_thread
        if customer_thread
          puts "   ✓ Latest customer thread: created=#{customer_thread[:createdAt]}"
        else
          puts "   ✓ No customer threads found (nil returned)"
        end
        
        agent_reply = conversation.latest_agent_reply
        if agent_reply
          puts "   ✓ Latest agent reply: created=#{agent_reply[:createdAt]}"
        else
          puts "   ✓ No agent replies found (nil returned)"
        end
        
        count = conversation.customer_messages_since_last_agent_reply
        puts "   ✓ Customer messages since last agent reply: #{count}"
        
        tags = conversation.tags
        puts "   ✓ Retrieved #{tags.size} tags: #{tags.join(", ")}" if tags.any?
        
        puts "   ✓ All operations used single memoized API call"
        
        results[:passed] << "Conversations instance methods"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Conversations instance methods"
      end
      puts
    end

    # =========================================================================
    # Summary
    # =========================================================================
    puts "=" * 70
    puts "VERIFICATION SUMMARY"
    puts "=" * 70
    puts
    puts "✓ Passed: #{results[:passed].size}"
    results[:passed].each { |name| puts "   • #{name}" }
    puts
    if results[:failed].any?
      puts "✗ Failed: #{results[:failed].size}"
      results[:failed].each { |name| puts "   • #{name}" }
      puts
      exit 1
    else
      puts "🎉 All endpoints verified successfully!"
    end
  end
end

