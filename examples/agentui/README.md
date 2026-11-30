# agentui

Native SwiftUI (macOS 26) ports of shadcn/ui's
[AI Elements](https://ui.shadcn.com/docs/ai-elements), as `#Preview` blocks.
Each element file compiles on its own with `Primitives.swift` (theme tokens,
buttons, badges, Trace, CodeBlock, shimmer, message bubbles) as a dependency:

	swiftpreview list -dep Primitives.swift Tool.swift
	swiftpreview render -dep Primitives.swift -at 1.5s -out /tmp/agentui Tool.swift

`go test .` compiles every file, renders every preview, and fails on blank or
placeholder renders.

State changes animate through the `Motion` springs and transitions in
`Primitives.swift`. Under Reduce Motion, insertions and swaps fall back to
opacity and springs to a short ease.

## AI Elements

- Chain of Thought: [ChainofThought.swift](ChainofThought.swift), https://ui.shadcn.com/docs/ai-elements/base/chain-of-thought
- Chat: [Chat.swift](Chat.swift), https://ui.shadcn.com/docs/ai-elements/base/chat
- Checkpoint: [Checkpoint.swift](Checkpoint.swift), https://ui.shadcn.com/docs/ai-elements/base/checkpoint
- Confirmation: [Confirmation.swift](Confirmation.swift), https://ui.shadcn.com/docs/ai-elements/base/confirmation
- Context: [Context.swift](Context.swift), https://ui.shadcn.com/docs/ai-elements/base/context
- File Tree: [FileTree.swift](FileTree.swift), https://ui.shadcn.com/docs/ai-elements/base/file-tree
- Inline Citation: [InlineCitation.swift](InlineCitation.swift), https://ui.shadcn.com/docs/ai-elements/base/inline-citation
- Message: [Message.swift](Message.swift), https://ui.shadcn.com/docs/ai-elements/base/message
- Model Selector: [ModelSelector.swift](ModelSelector.swift), https://ui.shadcn.com/docs/ai-elements/base/model-selector
- Plan: [Plan.swift](Plan.swift), https://ui.shadcn.com/docs/ai-elements/base/plan
- Prompt Input: [PromptInput.swift](PromptInput.swift), https://ui.shadcn.com/docs/ai-elements/base/prompt-input
- Queue: [Queue.swift](Queue.swift), https://ui.shadcn.com/docs/ai-elements/base/queue
- Reasoning: [Reasoning.swift](Reasoning.swift), https://ui.shadcn.com/docs/ai-elements/base/reasoning
- Sources: [Sources.swift](Sources.swift), https://ui.shadcn.com/docs/ai-elements/base/sources
- Stack Trace: [StackTrace.swift](StackTrace.swift), https://ui.shadcn.com/docs/ai-elements/base/stack-trace
- Subagent: [Subagent.swift](Subagent.swift), https://ui.shadcn.com/docs/ai-elements/base/subagent
- Suggestion: [Suggestion.swift](Suggestion.swift), https://ui.shadcn.com/docs/ai-elements/base/suggestion
- Task: [Task.swift](Task.swift), https://ui.shadcn.com/docs/ai-elements/base/task
- Terminal: [Terminal.swift](Terminal.swift), https://ui.shadcn.com/docs/ai-elements/base/terminal
- Test Results: [TestResults.swift](TestResults.swift), https://ui.shadcn.com/docs/ai-elements/base/test-results
- Tool: [Tool.swift](Tool.swift), https://ui.shadcn.com/docs/ai-elements/base/tool

## Coding agent app

Components for a native coding-agent window. Each compiles on its own with
`Primitives.swift`, except `AgentApp.swift`, which composes the others:

	swiftpreview render -width 1280 -height 800 -at 12s -dep Primitives.swift \
		-dep AppChrome.swift -dep Composer.swift -dep RunControl.swift \
		-dep Permissions.swift -dep DiffReview.swift -dep LiveTerminal.swift \
		-dep FileTree.swift -dep Transcript.swift -dep Reasoning.swift \
		-dep Plan.swift -dep Subagent.swift -dep Terminal.swift -dep Queue.swift \
		AgentApp.swift

- Agent App: [AgentApp.swift](AgentApp.swift), the whole 1280 x 800 window playing a scripted session
- App Chrome: [AppChrome.swift](AppChrome.swift), session sidebar, status bar, notification toasts
- Composer: [Composer.swift](Composer.swift), prompt field with @ mentions, slash commands, attachments, queueing
- Diff Review: [DiffReview.swift](DiffReview.swift), changed files with per-hunk accept and reject
- Live Terminal: [LiveTerminal.swift](LiveTerminal.swift), interactive terminal pane with tabs and exit status
- Permissions: [Permissions.swift](Permissions.swift), permission modes, approval prompts, allow/ask/deny rules
- Run Control: [RunControl.swift](RunControl.swift), working bar, interrupt and steer, error recovery cards
- Swarm: [Swarm.swift](Swarm.swift), a multi-agent swarm's overview, board, members, hive map and mentions graph
- Swarm Timeline: [SwarmTimeline.swift](SwarmTimeline.swift), progress reel, timeline viewer, stall alerts, large hive, empty and loading states
- Transcript: [Transcript.swift](Transcript.swift), long session transcript with find, folding, jump to latest
