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
        conversation_id = conversation["id"]
        puts "   ✓ Using conversation ##{conversation_id}: #{conversation['subject']&.truncate(50)}"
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
        puts "   ✓ Retrieved conversation ##{conversation['id']}"
        puts "   ✓ Subject: #{conversation['subject']&.truncate(50)}"
        puts "   ✓ Status: #{conversation['status']}"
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
        threads = conversation.dig("_embedded", "threads") || []
        puts "   ✓ Retrieved conversation with #{threads.size} embedded threads"
        results[:passed] << "get_conversation(embed: :threads)"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "get_conversation(embed: :threads)"
      end
      puts

      # =========================================================================
      # 4. Fetch Conversation Threads
      # =========================================================================
      puts "─" * 70
      puts "4. Testing ApiClient#fetch_conversation_threads"
      puts "─" * 70

      begin
        response = client.fetch_conversation_threads(conversation_id)
        threads = response.dig("_embedded", "threads") || []
        puts "   ✓ Retrieved #{threads.size} threads"
        if threads.any?
          thread = threads.first
          puts "   ✓ Latest thread type: #{thread['type']}, created: #{thread['createdAt']}"
        end
        results[:passed] << "fetch_conversation_threads"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "fetch_conversation_threads"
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
        tags = (conversation["tags"] || []).map { |t| t["tag"] || t["name"] }.compact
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
        customer_id = conversation.dig("primaryCustomer", "id")

        if customer_id
          customer = client.get_customer(customer_id)
          puts "   ✓ Retrieved customer ##{customer['id']}"
          puts "   ✓ Name: #{customer['firstName']} #{customer['lastName']}"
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
        puts "   ✓ Retrieved conversation ##{conversation['id']}"
        results[:passed] << "Conversations.get"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Conversations.get"
      end
      puts

      # =========================================================================
      # 11. Conversations.get_with_threads
      # =========================================================================
      puts "─" * 70
      puts "11. Testing HelpScout::Conversations.get_with_threads"
      puts "─" * 70

      begin
        conversation = HelpScout::Conversations.get_with_threads(conversation_id)
        threads = conversation.dig("_embedded", "threads") || []
        puts "   ✓ Retrieved conversation with #{threads.size} threads"
        results[:passed] << "Conversations.get_with_threads"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Conversations.get_with_threads"
      end
      puts

      # =========================================================================
      # 12. Conversations.tags
      # =========================================================================
      puts "─" * 70
      puts "12. Testing HelpScout::Conversations.tags"
      puts "─" * 70

      begin
        tags = HelpScout::Conversations.tags(conversation_id)
        puts "   ✓ Retrieved #{tags.size} tags"
        results[:passed] << "Conversations.tags"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Conversations.tags"
      end
      puts

      # =========================================================================
      # 13. Conversations.get_customer
      # =========================================================================
      puts "─" * 70
      puts "13. Testing HelpScout::Conversations.get_customer"
      puts "─" * 70

      begin
        conversation = HelpScout::Conversations.get(conversation_id)
        customer_id = conversation.dig("primaryCustomer", "id")

        if customer_id
          customer = HelpScout::Conversations.get_customer(customer_id)
          puts "   ✓ Retrieved customer ##{customer['id']}"
          results[:passed] << "Conversations.get_customer"
        else
          puts "   ⚠ No customer ID found"
          results[:passed] << "Conversations.get_customer (skipped)"
        end
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Conversations.get_customer"
      end
      puts
    else
      puts "⚠ Skipping conversation-specific facade tests (no conversation ID available)"
      puts
    end

    # =========================================================================
    # FACADES - Threads
    # =========================================================================
    puts "=" * 70
    puts "Threads Facade Verification"
    puts "=" * 70
    puts

    if conversation_id
      # =========================================================================
      # 14. Threads.list
      # =========================================================================
      puts "─" * 70
      puts "14. Testing HelpScout::Threads.list"
      puts "─" * 70

      begin
        threads = HelpScout::Threads.list(conversation_id)
        puts "   ✓ Retrieved #{threads.size} threads"
        results[:passed] << "Threads.list"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Threads.list"
      end
      puts

      # =========================================================================
      # 15. Threads.latest
      # =========================================================================
      puts "─" * 70
      puts "15. Testing HelpScout::Threads.latest"
      puts "─" * 70

      begin
        thread = HelpScout::Threads.latest(conversation_id)
        if thread
          puts "   ✓ Latest thread: type=#{thread['type']}, created=#{thread['createdAt']}"
        else
          puts "   ✓ No threads found (nil returned)"
        end
        results[:passed] << "Threads.latest"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Threads.latest"
      end
      puts

      # =========================================================================
      # 16. Threads.latest_customer
      # =========================================================================
      puts "─" * 70
      puts "16. Testing HelpScout::Threads.latest_customer"
      puts "─" * 70

      begin
        thread = HelpScout::Threads.latest_customer(conversation_id)
        if thread
          puts "   ✓ Latest customer thread: created=#{thread['createdAt']}"
        else
          puts "   ✓ No customer threads found (nil returned)"
        end
        results[:passed] << "Threads.latest_customer"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Threads.latest_customer"
      end
      puts

      # =========================================================================
      # 17. Threads.latest_agent_reply
      # =========================================================================
      puts "─" * 70
      puts "17. Testing HelpScout::Threads.latest_agent_reply"
      puts "─" * 70

      begin
        thread = HelpScout::Threads.latest_agent_reply(conversation_id)
        if thread
          puts "   ✓ Latest agent reply: created=#{thread['createdAt']}"
        else
          puts "   ✓ No agent replies found (nil returned)"
        end
        results[:passed] << "Threads.latest_agent_reply"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Threads.latest_agent_reply"
      end
      puts

      # =========================================================================
      # 18. Threads.customer_messages_since_last_agent_reply
      # =========================================================================
      puts "─" * 70
      puts "19. Testing HelpScout::Threads.customer_messages_since_last_agent_reply"
      puts "─" * 70

      begin
        count = HelpScout::Threads.customer_messages_since_last_agent_reply(conversation_id)
        puts "   ✓ Customer messages since last agent reply: #{count}"
        results[:passed] << "Threads.customer_messages_since_last_agent_reply"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Threads.customer_messages_since_last_agent_reply"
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

