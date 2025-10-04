# Discord Webhook Setup for TFT Tracker

This document explains how to configure Discord webhook notifications for monitoring the TFT Tracker bot.

## Overview

The TFT Tracker bot now includes comprehensive logging and monitoring via Discord webhooks. This system will send alerts for:

- 🚨 **Critical Errors**: System failures, database errors, API timeouts
- ⚠️ **Warnings**: Performance issues, rate limits, protection alerts
- 🗃️ **Database Operations**: Summoner registrations/unregistrations, bulk operations
- ℹ️ **System Info**: Startup notifications, heartbeats, system status
- 🛡️ **Protection Alerts**: When database protection system blocks dangerous operations

## Setting Up the Webhook

### Step 1: Create a Discord Webhook

1. Go to your Discord server
2. Right-click on the channel where you want to receive notifications
3. Select "Edit Channel" → "Integrations" → "Webhooks"
4. Click "New Webhook"
5. Give it a name like "TFT Tracker Monitor"
6. Copy the webhook URL

### Step 2: Configure the Environment Variable

Add the webhook URL to your `.env` file:

```env
WEBHOOK=https://discord.com/api/webhooks/YOUR_WEBHOOK_ID/YOUR_WEBHOOK_TOKEN
```

### Step 3: Restart the Bot

After adding the webhook URL, restart your TFT Tracker bot. You should see a test message in your Discord channel confirming the webhook is working.

## Database Protection Features

The bot now includes several safety mechanisms:

### 1. Operation Validation
- Validates summoner unregistration requests
- Blocks operations with invalid data
- Logs all database operations for audit trail

### 2. Bulk Operation Protection
- Prevents accidental mass deletions
- Limits bulk operations to 50 items maximum
- Sends warnings for operations affecting 10+ items

### 3. Error Monitoring
- Automatically detects and reports database errors
- Sends alerts for Redis connection issues
- Monitors API timeouts and failures

### 4. Audit Trail
- All database operations are logged with full context
- Webhook notifications provide real-time monitoring
- Failed operations are tracked and reported

## Message Types

### 🚨 Critical Errors (Red)
- Database connection failures
- Redis timeout errors
- System crashes or exceptions
- Protection system blocking dangerous operations

### ⚠️ Warnings (Orange)
- Performance degradation (slow operations)
- Rate limiting from Discord/Riot APIs
- Large bulk operations (10+ items)
- Memory or resource warnings

### 🗃️ Database Operations (Blue)
- Summoner registration/unregistration
- Admin user changes
- Guild configuration updates
- Data cleanup operations

### ℹ️ System Info (Green)
- Bot startup/restart notifications
- Periodic heartbeat messages (every 6 hours)
- System health checks
- Test webhook confirmations

### 🛡️ Protection Alerts (Orange-Red)
- Blocked operations due to validation failures
- Security-related events
- Suspicious activity detection

## Testing the Webhook

You can manually test the webhook by calling the test function in an Elixir console:

```elixir
Tft_tracker.Database.Initialization.test_webhook()
```

This will send a test message to your configured webhook channel.

## Monitoring Best Practices

1. **Set up a dedicated monitoring channel** for webhook notifications
2. **Configure Discord notification settings** to alert you for critical messages
3. **Review the logs regularly** to identify patterns or recurring issues
4. **Set up alerts** for repeated error messages that might indicate systemic problems

## Troubleshooting

### Webhook not working
- Verify the WEBHOOK environment variable is set correctly
- Check that the webhook URL is valid and the webhook hasn't been deleted
- Ensure the bot has internet access to reach Discord's API

### Too many notifications
- Adjust the log levels in the configuration
- Modify the criteria for webhook notifications in the StructuredLogger module
- Set up Discord channel mute settings for less critical notifications

### Missing notifications
- Check the bot logs for webhook delivery errors
- Verify the webhook has sufficient permissions in the Discord channel
- Ensure the webhook URL is accessible from the bot's network

## Security Considerations

- Keep your webhook URL secure - it provides write access to your Discord channel
- Consider using a private channel for monitoring notifications
- Regularly rotate webhook URLs if they might have been compromised
- Monitor webhook usage to detect any unauthorized access

## Configuration Options

The webhook system is designed to be non-intrusive. If no webhook is configured:
- The bot will continue to function normally
- All logging will still work through the standard Logger
- No errors will be thrown for missing webhook configuration

This ensures that the protection and monitoring features enhance the bot without breaking existing functionality.