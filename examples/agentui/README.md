# agentui

Native SwiftUI (macOS 26) ports of shadcn/ui's
[AI Elements](https://ui.shadcn.com/docs/ai-elements), as `#Preview` blocks.
Each element file compiles on its own with `Primitives.swift` (theme tokens,
buttons, badges, Trace, CodeBlock, shimmer, message bubbles) as a dependency:

	swiftpreview list -dep Primitives.swift Tool.swift
	swiftpreview render -dep Primitives.swift -at 1.5s -out /tmp/agentui Tool.swift

`go test .` compiles every file, renders every preview, and fails on blank or
placeholder renders.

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
