# Redis Configuration Fix

## Problem
The TFT Tracker bot was encountering "READONLY You can't write against a read only replica" errors when trying to perform write operations like setting notification channels or tracking summoners.

## Root Cause
The `REDIS_HOST` environment variable was pointing to a Redis read-only replica instead of the master Redis instance. In Redis master-slave configurations, only the master can accept write operations.

## Solution Implemented

### 1. Enhanced Redis Connection Validation
- Added `validate_redis_connection/1` function that tests both connectivity and write permissions
- Connection now fails early with clear error messages if Redis is read-only
- Prevents the bot from starting with invalid Redis configuration

### 2. Improved Error Handling
Enhanced error handling in critical write operations:
- `set_guild_channel/3` - Setting notification channels
- `register_summoner/8` - Tracking new summoners
- All write operations now return specific error messages

### 3. User-Friendly Error Messages
Updated Discord embed responses to provide clear guidance:
- Specific "Database Read-Only Error" messages
- Administrator guidance for fixing the configuration
- Detailed error information for troubleshooting

## Configuration Fix

### For Docker Deployments
Update your `.env` file to point to the master Redis instance:

```env
# WRONG - Points to read-only replica
REDIS_HOST=redis-replica.example.com

# CORRECT - Points to master Redis instance
REDIS_HOST=redis-master.example.com
```

### For Redis Cluster Deployments
Ensure you're connecting to a node that can handle write operations:

```env
# Use master node or a node configured for writes
REDIS_HOST=redis-cluster-master.example.com
REDIS_PORT=6379
```

### For Local Development
If using Docker Compose, ensure your Redis service is configured as master:

```yaml
services:
  redis:
    image: redis:alpine
    # No additional configuration needed for single-instance Redis
```

## Verification

After updating the configuration:

1. **Restart the bot** - The enhanced validation will test write permissions on startup
2. **Check logs** - Look for "Redis connection established and validated successfully"
3. **Test functionality** - Try setting a notification channel with `/set_channel`

## Error Messages You'll See

### Before Fix
```
READONLY You can't write against a read only replica.
Configuration Failed - Failed to save the notification channel. Please try again later.
```

### After Fix
```
🔒 Database Read-Only Error
The database is currently in read-only mode.

This typically means the Redis instance is configured as a replica rather than the master server.

For administrators:
• Check that REDIS_HOST points to the master Redis instance
• Verify Redis configuration allows write operations
• Contact your system administrator if this persists
```

## Files Modified
- `lib/redis_worker.ex` - Enhanced connection validation and error handling
- `lib/commands/set_channel.ex` - Improved error messages for channel setting
- `lib/commands/track.ex` - Better error handling for summoner tracking
- `lib/summoners/summoners_manager.ex` - Error propagation (already handled)

## Prevention
The enhanced validation ensures that:
1. The bot won't start with a read-only Redis configuration
2. Users get clear, actionable error messages
3. Administrators can quickly identify and fix configuration issues

*This fix is part of the enhanced TFT Tracker, based on TFT-LP-Tracker by SailorSnoW*