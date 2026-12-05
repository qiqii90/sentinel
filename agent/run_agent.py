"""Launch the Sentinel agent with a real LLM key, without exposing it.

The Pollinations credential lives in Muse's connector vault. This
launcher fetches only the authd surrogate for custom.pollinations, puts
it in LLM_API_KEY, and starts the agent in-process environment. The
egress proxy swaps the surrogate for the real key on requests to
text.pollinations.ai. The real key never appears in a file, a command
line, or a log.

Usage:
    python3 run_agent.py            # live mode (AI_MODE from .env, default api)
    AI_MODE=mock python3 run_agent.py   # rehearsal mode, no LLM call

NO_PROXY is sanitized because this VM's default value contains a
bracketed IPv6 literal that breaks Node's proxy handling.
"""

import os
import sys

AGENT_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, "/opt/muse/skills/custom-connector-setup/bin")


def main() -> int:
    env = dict(os.environ)
    env["NO_PROXY"] = "localhost,127.0.0.1"
    env["no_proxy"] = "localhost,127.0.0.1"
    env.setdefault("NODE_USE_ENV_PROXY", "1")

    if env.get("AI_MODE", "api") != "mock":
        from dynamic_credentials import dynamic_credential_entry

        entry = dynamic_credential_entry("custom.pollinations")
        env["LLM_API_KEY"] = str(entry["surrogate"]).strip()
        env.setdefault("LLM_BASE_URL", "https://text.pollinations.ai/openai")
        env.setdefault("LLM_MODEL", "gpt-oss-20b")

    os.chdir(AGENT_DIR)
    os.execvpe("npx", ["npx", "tsx", "src/index.ts"], env)
    return 1  # unreachable


if __name__ == "__main__":
    sys.exit(main())
