# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) once stable.

## [Unreleased]

### Added

- `AIKitOpenAI` model implementations: Responses API and Chat Completions language
  models, embeddings, image generation (incl. multipart edits), transcription, and speech.
- `dynamicTool(...)`: runtime-schema tools registered alongside statically-typed `ToolSpec`.
- `AIKitMCP`: Model Context Protocol client (Streamable HTTP, JSON-RPC) exposing MCP
  server tools as dynamic tools.
- `promptInputAddMenu { … }`: the menu the composer's `+` button opens. On iOS it's a glass panel
  drawn over the keyboard.
- `PromptInputPhotosButton`: a `+` menu item that turns the menu into a photo panel over the
  keyboard and hands back the photos picked.
- `promptInputModelPicker(_:selection:)`: model and reasoning-level picker in the composer.
- `promptInputDictation(_:)`: a microphone in the composer that dictates with any
  `TranscriptionModel`. Tap it to talk hands-free, then stop to put the text in the field or send
  to send it; or hold it to talk, let go to send, and slide left before letting go to cancel.
- `apple.transcription()` and `apple.transcription(locale:)`: speech to text on device with the
  system's speech model.
- `PromptInputAttachment`: what the composer holds besides text, a file or a quote. At rest the
  composer shows them as cards peeking out from behind its top edge; tapping one opens it.
- `assistantMessageOnCite(_:)`: adds Cite to a reply's context menu and hands back its text, to
  attach as a quote.

### Changed

- `TranscriptionRequest` gains `mediaType` and `providerOptions`; `SpeechRequest` gains
  `providerOptions` (additive).
- The composer is one surface: `+` moved inside it, and it rests as a single-line pill that opens
  into text above a row of controls when focused or holding content. Long text can expand it to
  fill the screen. Send shows grayed out while there's nothing to send.
- The composer's clear glass is tinted toward the background by default (white in light mode,
  black in dark), lightly at rest and more once it opens (with a touch of frost on iOS), so a
  conversation scrolling underneath shows through dimmed rather than competing with the composer.
  `ChatTheme.composer` gains `restingTintOpacity`, `openTintOpacity` and `openFrost` to tune it. `ChatTheme.composer.surfaceTint`
  still replaces the tint.
- At rest the composer is a narrower pill (300pt at most) that widens to the full width when it
  opens.
- `attachments` on `PromptInput`, `chatComposer(...)`, `promptInputBottomBar(...)` and
  `PromptInputStyleConfiguration` is now a `Binding<[PromptInputAttachment]>` (was
  `[ChatFilePart]`), so the composer can remove them. Wrap files with `.file(_:)`. Attachments no
  longer open the composer; only focus does.

### Removed

- `onAdd:` on `PromptInput`, `chatComposer(...)`, `promptInputBottomBar(...)` and
  `PromptInputStyleConfiguration`. Use `promptInputAddMenu { … }`.

### Fixed

- Pressing the composer lights its glass as one surface, instead of a second, rounder one inside it.
- Tapping the composer to open it no longer ends in a flash. On iOS its glass now fades the press
  glow out; before, it held the glow while the composer rose, then dropped it in a single frame.

## [0.1.0] - 2026-02-24

### Added

- Initial public release of AIKit Swift package products:
  - `AIKit`
  - `AIKitProviders`
  - `AIKitElements`
  - `AIKitOpenRouter`
  - `AIKitOpenAI`
  - `AIKitReplicate`
  - `AIKitFal`
  - `AIKitApple`
  - `AIKitMacro`
- Core APIs including `generateText`, `streamText`, tool loop support, approvals, and chat/session surfaces.
- Provider implementations for OpenRouter, Replicate, and Fal.
- Parity-oriented tests across core and provider modules.
- Public documentation and contribution/security/community policy docs.

### Known limitations

- `AIKitOpenAI` currently exposes provider/model surfaces, but concrete model implementations are not yet available and throw `AIKitError.notImplemented(...)`.
- APIs may still evolve while the project is pre-1.0.

[0.1.0]: https://github.com/jcfontecha/ai-kit/releases/tag/v0.1.0
