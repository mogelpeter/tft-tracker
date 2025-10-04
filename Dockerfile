FROM elixir:slim

# Add build argument for cache busting
ARG BUILD_DATE=unknown
ARG GIT_COMMIT=unknown

# Install system dependencies
RUN apt-get update && \
    apt-get install -y ca-certificates openssl git && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Copy dependency files first for better caching
COPY mix.exs mix.lock ./

# Get dependencies first (this layer will be cached if mix files don't change)
RUN mix local.hex --force && \
    mix local.rebar --force && \
    mix deps.get

# Copy source code (this layer changes with each code update)
COPY . .

# Add build metadata for debugging
RUN echo "Build Date: ${BUILD_DATE}" > /app/BUILD_INFO && \
    echo "Git Commit: ${GIT_COMMIT}" >> /app/BUILD_INFO && \
    echo "Built at: $(date)" >> /app/BUILD_INFO

# Get dependencies again in case mix.exs changed, then compile
RUN mix deps.get && \
    mix compile && \
    echo "Compilation completed at: $(date)"

# Add build info display on startup
RUN echo '#!/bin/bash' > /app/startup.sh && \
    echo 'echo "🔍 Build Information:"' >> /app/startup.sh && \
    echo 'cat /app/BUILD_INFO' >> /app/startup.sh && \
    echo 'echo ""' >> /app/startup.sh && \
    echo 'exec "$@"' >> /app/startup.sh && \
    chmod +x /app/startup.sh

ENTRYPOINT ["/app/startup.sh"]
CMD ["iex", "-S", "mix"]