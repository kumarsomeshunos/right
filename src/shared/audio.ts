/** All audio inside the app is mono 16-bit at the only rate OpenAI accepts. */
export const SAMPLE_RATE = 24_000
export const FRAME_MS = 20
export const FRAME_SAMPLES = (SAMPLE_RATE * FRAME_MS) / 1000

/** How long someone must be quiet before their turn counts as over. Shorter is faster but cuts people off. */
export const SHORTEST_PAUSE_MS = 300
export const LONGEST_PAUSE_MS = 3_000
export const DEFAULT_PAUSE_MS = SHORTEST_PAUSE_MS
