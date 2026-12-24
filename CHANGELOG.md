# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) once stable.

## [Unreleased]

### Added

- `PromptInputAttachment.Content.item(_:)`: something of the app's own goes with a message, such as a note or a saved page,
  as a `ChatAttachedItem`: a card with its picture and name. In the conversation, `ConversationPicture.item` shows the
  pictures that are of one item as one such card, and `onConversationItemOpen(_:)` opens it. Those are for the `.group`
  arrangement.
- A question whose every option has a `picture` is answered by the pictures: large and whole, side by side in a row that
  scrolls sideways when there are many, each with its words under it. Those of a `multiSelect` question are numbered in
  the order they are picked. Holding one shows all of it, and opens `link`, where it is from. `pictureBadge` stands in its
  corner, and `pictureLabel` is what VoiceOver says it is. Questions without pictures, or with only some, stay a list, and
  so does one asked in accessibility text sizes.
- `AskUserQuestion.Option.id`: answers name an option by it, so two can have the same label. It is the label unless given.
- Dictation never ends without a word. A recording that is silent, can't be read or isn't transcribed says so in the
  composer's own row, with Try again, and is kept until its words are in the field or it is cancelled, which a question in the composer allows too. What was said lands in the draft
  too when a call, another sound or the composer going away ends it. `promptInputDraftID(_:)` names a draft, whose
  recording is then there again in its next composer. `promptInputDictation(_:onEvent:)` tells an app's log each step,
  never the words.
- One dictation records at a time, and the app's own sound settings come back after it.
- `ChatTheme.ComposerTheme.showsSend`: `false` takes send away from a composer that is part of a larger form, whose own
  buttons say what happens with the message. A dictation then ends with ✓ and goes in the field.
- `ChatTheme.ComposerTheme.staysInOneRow`: the Mac's composer in one row, for a field that stands by itself over a page. It
  grows with the lines typed, its controls at the last one, and opens for attachments, a header, an edit, a question or a
  quote.
- `ChatTheme.ComposerTheme.cursorColor`: the color of the Mac's cursor in the text, where the system's stays blue in an app
  with a `tint` of its own.
- `conversationShowsRepliesFromTheirStart()`: on iPhone and iPad, a reply taller than the conversation is read from its
  first line. The conversation follows the work and the words until that line is at the top, and stays there.
- `promptInputOpens(_:)`: a composer that stays one row and stands for a larger one somewhere else, such as in a sheet. A tap
  on its draft opens that one; its microphone and send work in place. `promptInputDictationPrompt()` says "Release to
  send" above a surface the app draws around a bare `PromptInputField`.
- `TranscriptionModel.prepare()` fetches a language ahead of time. The composer asks for it once the microphone is allowed.

- `PromptInputPhotosButton(matching:onPickItems:)`: the photo panel can offer clips too. The items it hands over carry the
  photo library's names for them (`itemIdentifier`).
- `PromptInputPhotosButton(confirms: true)`: the photo panel has an Attach button that says how many photos are
  picked. Only that attaches them; Back, or a tap outside the panel, leaves the message as it was.
- `ChatTransport.addToolApprovalResponse(_:)` and `addToolOutput(_:)`: a transport gets the
  user's tool answers while its stream is still open. Both do nothing by default.
- `AIKitClaudeCode` (macOS): `ClaudeCode` finds the user's own installed `claude`, reports its
  sign-in and reads past sessions. `ClaudeCodeTransport` runs a `ChatStore` chat on that
  Claude Code, with its permission prompts and questions answered in the app.
  - `chat.stop()` always ends the turn. Prompts still waiting, or arriving after the stop, are
    declined. A message that hadn't started is withdrawn from Claude Code's queue. If Claude Code
    doesn't end the turn within 10 seconds, the process is ended and started again.
  - When the `claude` process ends (a crash, a failed sign-in), the next message starts it again
    with `--resume`.
  - An answer to a question that isn't an object declines the question and the chat carries on.
  - `ClaudeCode.locate()` looks for an executable `claude` on the login shell's `PATH`, then
    where Claude Code's installers put it, so a shell alias doesn't stand in for one. Output from
    something the login shell left running no longer stalls it.
  - `close()` signals the whole process group (SIGTERM, then SIGKILL) and lets go of its pipes.
  - Reloaded history shows a tool call that never got a result as failed, and keeps the
    conversation from before a `/compact`.
  - A subagent's tool call that asked permission is resolved when its result arrives.
- Claude Code's tools read in words. `Skill` shows as "Using the slate skill" / "Used the slate skill",
  `AskUserQuestion` as "Asking" / "Asked" with the question, and `TodoWrite`, `WebSearch`, `Task`,
  `ExitPlanMode`, `WebFetch`, `MultiEdit` and `NotebookEdit` stop showing raw names. The approval card
  now says what will run in the same words as its row (`Approve running “git push origin main”?`,
  `Approve editing “Chat/Conversation.swift”?`, `Approve using the slate skill?`) instead of the tool's
  name. `ToolWorkPresentation.approvalMessage(for:statusStrings:provider:)` builds that sentence.
- `AIKitOpenAI` model implementations: Responses API and Chat Completions language
  models, embeddings, image generation (incl. multipart edits), transcription, and speech.
- `dynamicTool(...)`: runtime-schema tools registered alongside statically-typed `ToolSpec`.
- `AIKitMCP`: Model Context Protocol client (Streamable HTTP, JSON-RPC) exposing MCP
  server tools as dynamic tools.
- `promptInputAddMenu { … }`: the menu the composer's `+` button opens. On iOS it's a glass panel
  drawn over the keyboard.
- `PromptInputPhotosButton`: a `+` menu item that turns the menu into a photo panel over the
  keyboard and hands back the photos picked. `onPickItems` hands back the picker's own items, for a host
  that keeps the photos' files.
- `promptInputSendLabel(_:)`: a word on the composer's send button in place of its arrow.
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
- Cite with a comment: given `attachments`, `chatComposer` offers Cite on replies. Cite opens a
  comment step in the composer, and Attach adds one quote holding the cited words and the comment.
  Tapping an attached quote edits its comment.
- `PromptInputQuote`: a quote's text, the person's comment, and the message it came from.
- `conversationUserMessageQuotes(_:)`: draws the quotes a sent message cited, with their comments,
  above its bubble.
- `UserMessageQuoteCard`: one such quote with its comment, for a host that draws a user message of its own.
- `onPromptInputCitingChange(_:)`: tells a host when the composer starts or stops taking a comment.
- `ChatTheme.Tool.failureStyle`: `.neutral` draws failed, denied and rejected tool work in the same
  secondary colors as work that succeeded, the glyph and the words carrying the failure, instead of red
  (`.destructive`, the default). Covers work rows, group summaries, `ToolPartReasoningView`, a failed
  payload's code block and a rejected `ApprovalBanner`.
- `ChatTheme.ComposerTheme.emptySendVisibility`: `.disabled` keeps send showing grayed out beside the
  dictation microphone while there's nothing to send, at rest and open, so the composer reads as a place to
  type. The resting pill's placeholder centers in the space between the controls, so a longer one still
  fits beside both.
- `ChatTheme.ComposerTheme.surfaceIsInteractive`: `false` keeps the composer's glass still under a touch, for
  a composer on a large surface such as a sheet.
- `ToolGrouping.alwaysVisibleDataTypes` and `keepingVisible(dataTypes:)`: `data-*` parts that never fold
  into a completed turn's `Worked for …` disclosure. They show above its header in the order they came, for
  parts a person must always see, such as a message they sent while the turn worked.
- `conversationTextSelection(_:)`: on iOS a long press on a message's words starts the system's text
  selection instead of opening the message menu. The edit menu has Copy, Cite (quoting only the selected
  words), Regenerate on replies and Edit on the person's own messages, beside the system's items. Replies
  keep their Markdown look, size and spacing; code blocks and tables keep their own views. Off by default.
- `UserBubble(text:messageID:)`: the message the bubble's words belong to, for Cite.
- `ToolGrouping.answerToolNames` and `keepingWithAnswer(toolNames:)`: tools whose calls show part of the
  answer (videos, pictures, a button to connect an account). They never fold into a completed turn's
  `Worked for …` disclosure; they stay with the final response, under the fold's header, in the order they came.

- `ChatTheme.ComposerTheme.surface`, `size` and `questionStyle`: a composer that sits in a glass sheet can be one flat
  color (`.fill`) at its full width, with larger controls (`.large`), and ask a question as the question and its
  answers alone (`.plain`). The defaults (`.glass`, `.regular`, `.detailed`) are the composer as it was.
- `AskUserQuestion.Option.picture`: a picture of the answer, shown before its words.
  `AskUserQuestion.customAnswerPlaceholder`: what the empty field says while it can answer.
- `ChatTheme.BubbleTheme.cornerRadius` and `padding`, and `ChatTheme.MessageTheme.pictures`: how a sent message's
  bubble and pictures are shaped. A picture can keep its own shape (`keepsShape`) instead of filling a square, and one
  that is only a web address can be fetched and drawn (`loadsLinks`) instead of showing as an icon.
- `ChatTheme.PictureTheme.arrangement`: `.group` stands a sent message's pictures in one block against its edge, as
  squares cropped to the middle, with how many are left over the sixth. A tap opens them full screen. The default,
  `.row`, is the row as it was. `conversationPictures(_:)` says which stand for a
  clip, with its length, and which are cropped from their top. It can also hand over a small copy of a picture, which
  shows from the first moment, until the attachment has been read.
- `conversationAnchorsNewUserMessagesToTop(_:peek:)`: how much of the conversation stays in view above a message just
  sent. 64 points, as it was, unless given.
- `conversationScrollsToSentMessages(_:)`: takes a reader who is further up to the end when they send a message. Off
  by default.
- `conversationSoftensTopEdge(_:)`: gives an iPhone or iPad conversation the system's soft scroll edge at its top.
- `conversationWorkLines(_:)`: shows a turn's work as plain lines in the app's own words, the last four of them, with a
  circular loader after the one going on. At the reply's first words they fold into a `Worked for …` header in whole
  seconds (`Stopped after …` for a turn someone stopped), which opens to all of them. `data-*` parts stay in sight. Tool
  calls and reasoning aren't drawn. Approvals aren't handled yet: such a call shows, but the lines go on. Off by default.
- `ClaudeCodeTransport(permissionMode:)`: Claude Code's `--permission-mode`. In `auto` Claude Code reviews
  actions itself instead of asking about each.

### Changed

- `ApprovalBanner` is one flat card in the transcript's own colors. It no longer has yellow-tinted glass and a
  warning triangle, which macOS turned gray in a window behind another. `title` is optional, and a tool waiting
  for approval shows only what will run.
- A live work log row swaps tools with a quick fade: the next tool's line fades in as the last one fades out,
  both drifting up a few points. Nothing clips them, so the outgoing line no longer slides behind an edge.
- A new composer placeholder crossfades with the old one in place, instead of the old one vanishing before
  the new one fades in. Changing it often, or again mid-fade, doesn't snap or move the field.
- Send takes taps anywhere in its 36pt control slot. Grayed out on the resting composer, a tap on it opens the
  composer.
- Once a turn folds, its final response keeps the identity it had while the turn was live, so its views
  aren't rebuilt as the fold appears.
- `PromptInputAttachment.Content.quote` carries a `PromptInputQuote` instead of a `String`.
  `PromptInputAttachment.quote(_:comment:messageID:)` still builds one from text.
- Cite takes a reply's words without their Markdown marks. Cite and Copy keep a reply's paragraphs
  apart instead of running them together.
- `promptInputAccessory` panels take taps on every row; a panel taller than the composer's bar no
  longer loses its top rows to the conversation.
- `TranscriptionRequest` gains `mediaType` and `providerOptions`; `SpeechRequest` gains
  `providerOptions` (additive).
- The composer is one surface: `+` moved inside it, and it rests as a single-line pill that opens
  into text above a row of controls when focused or holding content. Long text can expand it to
  fill the screen. Send shows grayed out while there's nothing to send.
- The composer is the system's regular glass, the same at rest and open, in light and dark.
  `ChatTheme.composer.surfaceTint` colors it.
- At rest the composer sits 12pt further in from each side, and widens when it opens.
- `attachments` on `PromptInput`, `chatComposer(...)`, `promptInputBottomBar(...)` and
  `PromptInputStyleConfiguration` is now a `Binding<[PromptInputAttachment]>` (was
  `[ChatFilePart]`), so the composer can remove them. Wrap files with `.file(_:)`. Attachments no
  longer open the composer; only focus does.
- On macOS the composer is always open, with text that grows up to 10 lines above a row of smaller
  controls. Return sends, Shift-Return and Option-Return start a new line, and Escape leaves an edit
  or a comment on a quote. It takes focus when the window opens with nothing else focused. Its glass
  stays still under the pointer, and `+`, the microphone and the model picker light up on hover.
- On macOS the model picker is a menu: the models, then the selected model's reasoning levels.
- On macOS the conversation and its composer share a centered column at most 720pt wide.
- On macOS a work group lists every row it holds when opened, instead of more than eight rows in a
  264pt scroll inside the conversation.
- On macOS tool rows, work groups and a turn's `Worked for …` fold brighten their chevron on hover, and
  Right Arrow and Left Arrow open and close them when focused.
- On macOS `ApprovalBanner` answers from the keyboard: Command-Return approves and Command-Period
  rejects. Each button's tooltip names its key.

### Removed

- `onAdd:` on `PromptInput`, `chatComposer(...)`, `promptInputBottomBar(...)` and
  `PromptInputStyleConfiguration`. Use `promptInputAddMenu { … }`.

### Fixed

- `PromptInput` at the accessibility text sizes shows four lines before it scrolls, not eight, so its
  buttons stay above the keyboard. The arrow, Stop and check no longer outgrow their circle.
- The add menu's titles are no longer cut off at the accessibility text sizes.
- VoiceOver on iPhone and iPad reads the composer's + and model buttons once, without a second element behind each.
- A reply's row on iPhone and iPad grows with its words as they arrive and wrap, instead of cutting them off or
  running up into the row above.
- Scrolling back to a short reply on iPhone and iPad no longer shows it too low, over the message below, when a longer
  one had its cell before.
- The Mac composer no longer cuts off the ends of its lines, or shows a scroll bar beside text that fits on a
  Mac set to always show scroll bars.
- A turn that is stopped, disconnects or fails leaves its open text and reasoning finished where they stopped,
  so a reasoning row reads "Thought" instead of "Thinking" after the turn has ended.
- Pressing the composer lights its glass as one surface, instead of a second, rounder one inside it.
- Tapping the composer to open it no longer ends in a flash. On iOS its glass now fades the press
  glow out; before, it held the glow while the composer rose, then dropped it in a single frame.
- On macOS, Return in the composer sends instead of selecting the text, and pasting or dropping an
  image attaches it through `onPasteImages`.
- On macOS, opening or closing a tool row, work group, fold, reasoning trace or code block's wrap at the
  bottom of the conversation no longer pushes the clicked header up under the pointer: the row grows
  below it. Following the bottom resumes once the row settles, if the end is still in view.
- On macOS a Markdown table in a wide conversation keeps its header row and every row, at its natural
  width, instead of spreading its columns and clipping its last row.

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
