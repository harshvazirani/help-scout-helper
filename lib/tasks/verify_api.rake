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
    # 1. List Conversations (to get a conversation ID for other tests)
    # =========================================================================
    puts "─" * 70
    puts "1. Testing ApiClient#list_conversations"
    puts "─" * 70

    begin
      response = client.list_conversations(per_page: 5)
      conversations = response.dig("_embedded", "conversations") || []

      if conversations.any?
        puts "   ✓ Found #{conversations.size} conversations"
        conversation = conversations.first
        conversation_id = conversation["id"]
        puts "   ✓ Using conversation ##{conversation_id}: #{conversation['subject']&.truncate(50)}"
        results[:passed] << "list_conversations"
      else
        puts "   ⚠ No conversations found - some tests will be skipped"
        conversation_id = nil
        results[:passed] << "list_conversations (empty)"
      end
    rescue => e
      puts "   ✗ FAILED: #{e.class} - #{e.message}"
      results[:failed] << "list_conversations"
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
      # 5. List Tags
      # =========================================================================
      puts "─" * 70
      puts "5. Testing ApiClient#list_tags"
      puts "─" * 70

      begin
        tags = client.list_tags(conversation_id)
        puts "   ✓ Retrieved #{tags.size} tags: #{tags.join(', ').truncate(60)}"
        original_tags = tags
        results[:passed] << "list_tags"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "list_tags"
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

      # =========================================================================
      # 8. Patch Conversation (read subject, update, restore)
      # =========================================================================
      puts "─" * 70
      puts "8. Testing ApiClient#patch_conversation"
      puts "─" * 70

      begin
        conversation = client.get_conversation(conversation_id)
        original_subject = conversation["subject"]

        # Update subject
        test_subject = "#{original_subject} [API Test]"
        client.patch_conversation(conversation_id, "replace", "/subject", test_subject)
        puts "   ✓ Updated subject successfully"

        # Verify update
        updated = client.get_conversation(conversation_id)
        if updated["subject"] == test_subject
          puts "   ✓ Verified subject was updated"
        end

        # Restore original
        client.patch_conversation(conversation_id, "replace", "/subject", original_subject)
        puts "   ✓ Restored original subject"
        results[:passed] << "patch_conversation"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "patch_conversation"
        # Try to restore
        begin
          client.patch_conversation(conversation_id, "replace", "/subject", original_subject) if original_subject
        rescue
          # Ignore restore errors
        end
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
    # 9. Conversations.list
    # =========================================================================
    puts "─" * 70
    puts "9. Testing HelpScout::Conversations.list"
    puts "─" * 70

    begin
      conversations = HelpScout::Conversations.list(per_page: 3)
      puts "   ✓ Retrieved #{conversations.size} conversations"
      results[:passed] << "Conversations.list"
    rescue => e
      puts "   ✗ FAILED: #{e.class} - #{e.message}"
      results[:failed] << "Conversations.list"
    end
    puts

    # =========================================================================
    # 10. Conversations.unassigned
    # =========================================================================
    puts "─" * 70
    puts "10. Testing HelpScout::Conversations.unassigned"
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
    # 10b. Conversations.get_all_unassigned
    # =========================================================================
    puts "─" * 70
    puts "10b. Testing HelpScout::Conversations.get_all_unassigned"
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
      # 11. Conversations.get
      # =========================================================================
      puts "─" * 70
      puts "11. Testing HelpScout::Conversations.get"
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
      # 12. Conversations.get_with_threads
      # =========================================================================
      puts "─" * 70
      puts "12. Testing HelpScout::Conversations.get_with_threads"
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
      # 13. Conversations.tags
      # =========================================================================
      puts "─" * 70
      puts "13. Testing HelpScout::Conversations.tags"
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
      # 14. Conversations.get_customer
      # =========================================================================
      puts "─" * 70
      puts "14. Testing HelpScout::Conversations.get_customer"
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
      # 15. Threads.list
      # =========================================================================
      puts "─" * 70
      puts "15. Testing HelpScout::Threads.list"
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
      # 16. Threads.latest
      # =========================================================================
      puts "─" * 70
      puts "16. Testing HelpScout::Threads.latest"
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
      # 17. Threads.latest_customer
      # =========================================================================
      puts "─" * 70
      puts "17. Testing HelpScout::Threads.latest_customer"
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
      # 18. Threads.latest_agent_reply
      # =========================================================================
      puts "─" * 70
      puts "18. Testing HelpScout::Threads.latest_agent_reply"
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
      # 19. Threads.count
      # =========================================================================
      puts "─" * 70
      puts "19. Testing HelpScout::Threads.count"
      puts "─" * 70

      begin
        count = HelpScout::Threads.count(conversation_id)
        puts "   ✓ Thread count: #{count}"
        results[:passed] << "Threads.count"
      rescue => e
        puts "   ✗ FAILED: #{e.class} - #{e.message}"
        results[:failed] << "Threads.count"
      end
      puts

      # =========================================================================
      # 20. Threads.customer_messages_since_last_agent_reply
      # =========================================================================
      puts "─" * 70
      puts "20. Testing HelpScout::Threads.customer_messages_since_last_agent_reply"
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

