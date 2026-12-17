import Foundation

/// The speech model that answers what the overlay hears. Only Realtime models can take streamed
/// audio over a websocket, so this list is short by necessity.
enum RealtimeModel: String, CaseIterable, Identifiable {
    case mini = "gpt-realtime-2.1-mini"
    case full = "gpt-realtime-2.1"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mini: return "Realtime mini"
        case .full: return "Realtime"
        }
    }

    /// Per 1M audio tokens, input / output.
    var price: String {
        switch self {
        case .mini: return "$10 / $20 per 1M"
        case .full: return "$32 / $64 per 1M"
        }
    }

    /// OpenAI's own positioning, not a measurement.
    ///
    /// These two models ship the **identical** one-line description in OpenAI's docs —
    /// "Reasoning model with tool use" — so there is no published basis for ranking one above
    /// the other, and these labels deliberately state facts rather than quality. The only
    /// relative claim OpenAI makes is in the voice cost guide: the mini's tradeoff "tends to be
    /// intelligence related to instruction following and function calling". Checked 2026-09-15.
    var tier: String {
        switch self {
        case .mini: return "Distilled · faster"
        case .full: return "Full model"
        }
    }

    /// What an hour of continuous listening costs, roughly.
    ///
    /// Audio bills at 1 token per 100 ms — 36,000 input tokens an hour. That alone is $0.36 on
    /// mini and $1.15 on the full model; the figures below add a rough allowance for replies.
    /// Treat them as a floor: the whole conversation is re-sent on every response, so a talkative
    /// call costs more than this, and a quiet one less.
    var estimatedCost: String {
        switch self {
        case .mini: return "≈$0.40/hr"
        case .full: return "≈$1.30/hr"
        }
    }

    static let fallback = RealtimeModel.mini
}

/// The model that answers a screenshot. Any current model with image input works here, since it
/// is an ordinary Responses call rather than a live session.
enum VisionModel: String, CaseIterable, Identifiable {
    case luna = "gpt-5.6-luna"
    case terra = "gpt-5.6-terra"
    case sol = "gpt-5.6-sol"
    case astra = "gpt-6-astra"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .luna: return "5.6 Luna"
        case .terra: return "5.6 Terra"
        case .sol: return "5.6 Sol"
        case .astra: return "6 Astra"
        }
    }

    /// Per 1M tokens, input / output.
    var price: String {
        switch self {
        case .luna: return "$0.20 / $1.20 per 1M"
        case .terra: return "$2 / $12 per 1M"
        case .sol: return "$4 / $20 per 1M"
        case .astra: return "$10 / $50 per 1M"
        }
    }

    /// OpenAI's own tier wording, quoted — an ordering, not a score.
    ///
    /// OpenAI publishes no benchmark for any of these models, so there is nothing to show as a
    /// number. The ordering below is documented three independent ways: each GPT-5.6 page states
    /// its legacy tier (Sol = the old unsuffixed tier, Terra = mini, Luna = nano); the Astra
    /// guide says it is "more intelligent and capable than prior models like GPT-5.6 Sol"; and
    /// the deprecations table maps gpt-5 → sol, gpt-5-mini → terra, gpt-5-nano → luna.
    ///
    /// Source: developers.openai.com/api/docs/models/<id>.md, checked 2026-09-15.
    /// Note "Cost-optimized" is OpenAI's framing — they never call Luna inaccurate.
    var tier: String {
        switch self {
        case .luna: return "Cost-optimized"
        case .terra: return "Balanced"
        case .sol: return "Flagship"
        case .astra: return "Most capable"
        }
    }

    /// What one screenshot costs, roughly.
    ///
    /// Assumes a full-screen capture at `detail: "high"` — on the order of 2,000 input tokens —
    /// plus a short prompt and a ~150 token answer. A denser screen costs a little more.
    var estimatedCost: String {
        switch self {
        case .luna: return "≈$0.001/shot"
        case .terra: return "≈$0.006/shot"
        case .sol: return "≈$0.01/shot"
        case .astra: return "≈$0.03/shot"
        }
    }

    static let fallback = VisionModel.sol
}
