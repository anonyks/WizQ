<div align="center">

# WizQ

**WizQ: point at a Quiz, get an answer.**

A macOS helper that reads on-screen text and asks an LLM for the correct.

[![Platform: macOS 14+](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey.svg)](#requirements)
[![Swift: 5](https://img.shields.io/badge/swift-5-orange.svg)](#requirements)

</div>

---

WizQ runs in full stealth mode, reading your selection, accessibility text, or cursor crop on trigger.

## Features

- Reads selected text or accessibility tree first with zero screen capture (no recording indicator); cursor-crop fallback only when unavailable
- Gemini, OpenAI, Anthropic, OpenRouter, Cohere, and Ollama
- Multi-key rotation with cooldown and failover
- Key-hold and four-finger trackpad triggers

## Requirements

macOS 14+, Swift 5 (Xcode CLT), provider API key, and Accessibility / Input Monitoring / Screen Recording permissions.

## Install

```zsh
git clone https://github.com/anonyks/WizQ.git && cd WizQ && ./install.sh
```

Builds `bin/wizq`, creates `wizq.json` from `wizq.example.json`, links `wizq`, and runs `--setup`.

## Configuration

Run `wizq --config` (never commit `wizq.json`):

| Option | Description |
|---|---|
| `provider`, `model` | `gemini`, `openai`, `anthropic`, `openrouter`, `cohere`, or `ollama` + model |
| `apiKeys` | Keys for rotation and failover |
| `cropWidth`, `cropHeight` | Cursor capture box (px) |
| `blinkOnMs`, `blinkOffMs` | Caps Lock blink timing (ms) |
| `hapticIntensity`, `hapticGapMs` | Trackpad strength (`1-6`) and tap gap (ms) |
| `badgeFontSize`, `badgeColor`, `badgeDurationSec` | Menu bar size (`pt`), color (name/`#RRGGBB`), timeout (s) |
| `holdSeconds`, `fourFingerHoldSeconds` | Hold duration (s) for key and trackpad triggers |

## Usage

| Action | Trigger |
|---|---|
| Menu bar letter (`a-e`, click clears) | Hold `Fn` or 4-finger trackpad hold |
| Caps Lock blink (`1-5`x) | Hold `Shift` |
| Trackpad taps (`1-5`x) | Hold `Option` |

```zsh
wizq              # start listener
wizq --quiet      # no console logs
wizq --stealth    # detach quietly, close terminal
wizq --kill       # stop running instances
wizq --config     # edit wizq.json (--print to dump)
wizq --setup      # check permissions
wizq --test-llm   # test API keys
wizq --test-hw    # test hardware feedback
```

## Permissions & Notes

- **Accessibility / Input Monitoring / Screen Recording**: enabled in System Settings > Privacy & Security (`--setup` opens missing panes).
- Trackpad touch/haptics use `MultitouchSupport` (private framework, may change across macOS releases).
- Screen captures are temporary and deleted immediately after each request.

## License

Not yet chosen.

---

Need API keys (any provider)? Message [@AnonyKs_xD](https://t.me/AnonyKs_xD) on Telegram.
