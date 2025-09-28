FROM elixir:slim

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

# Copy source code
COPY . .

# Get dependencies again in case mix.exs changed, then compile
RUN mix deps.get && mix compile

CMD ["iex", "-S", "mix"]