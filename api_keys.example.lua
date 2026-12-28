-- Example shared API keys file.
-- Copy to: <koreader>/settings/api_keys.lua (never commit real keys).
return {
    -- Optional (Tier 2): Hardcover.app personal API token (from hardcover.app/account/api)
    hardcover_token = "",

    -- Optional (Tier 3): BYO AI provider ("gemini", "openai", "claude", or OpenAI-compatible "ollama")
    ai_provider = "gemini",
    ai_api_key = "",
    -- Optional overrides:
    -- ai_model = "gemini-2.5-flash",
    -- base_url = "http://localhost:11434/v1/chat/completions",
}
