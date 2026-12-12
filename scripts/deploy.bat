@echo off
REM TFT Tracker Deployment Script for Windows
REM This script ensures a clean deployment with the latest code

echo TFT Tracker Deployment Script
echo ================================

REM Check if Docker is running
docker info >nul 2>&1
if errorlevel 1 (
    echo Docker is not running. Please start Docker Desktop first.
    pause
    exit /b 1
)

echo Step 1: Stopping existing containers...
docker compose down 2>nul

echo Step 2: Cleaning up old images and containers...
docker compose rm -f 2>nul
docker image prune -f >nul 2>&1

echo Step 3: Building fresh images no cache...
docker compose build --no-cache

echo Step 4: Running environment validation...
docker compose run --rm tft_tracker mix run --no-start validate_environment.exs
if errorlevel 1 (
    echo Environment validation failed!
    echo See the Troubleshooting section of README.md
    pause
    exit /b 1
)

echo Environment validation passed

echo Step 5: Starting services...
docker compose up -d

echo Step 6: Checking service status...
timeout /t 5 >nul
docker compose ps

echo Step 7: Following logs press Ctrl+C to stop...
echo Look for these success messages:
echo   - "Redis connection established and validated successfully"
echo   - "TFT Tracker application started successfully"
echo.
docker compose logs -f tft_tracker