#!/bin/bash

# TFT Tracker Deployment Script
# This script ensures a clean deployment with the latest code

set -e

echo "🚀 TFT Tracker Deployment Script"
echo "================================"

# Check if Docker is running
if ! docker info > /dev/null 2>&1; then
    echo "❌ Docker is not running. Please start Docker first."
    exit 1
fi

echo "📋 Step 1: Stopping existing containers..."
docker-compose down || true

echo "🧹 Step 2: Cleaning up old images and containers..."
# Remove old containers and images
docker-compose rm -f || true
docker image prune -f || true

echo "🔨 Step 3: Building fresh images (no cache)..."
export BUILD_DATE=$(date)
export GIT_COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo 'unknown')
docker-compose build --no-cache

echo "🔍 Step 4: Running environment validation..."
# Create a temporary container to run validation
if docker-compose run --rm tft_tracker mix run validate_environment.exs; then
    echo "✅ Environment validation passed"
else
    echo "❌ Environment validation failed!"
    echo "📖 Please check DEPLOYMENT_TROUBLESHOOTING.md for solutions"
    exit 1
fi

echo "🚀 Step 5: Starting services..."
docker-compose up -d

echo "📊 Step 6: Checking service status..."
sleep 5
docker-compose ps

echo "📝 Step 7: Following logs (press Ctrl+C to stop)..."
echo "Look for these success messages:"
echo "  - 'Redis connection established and validated successfully'"
echo "  - 'TFT Tracker started successfully'"
echo ""
docker-compose logs -f tft_tracker