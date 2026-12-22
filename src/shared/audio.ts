/** All audio inside the app is mono 16-bit at the only rate OpenAI accepts. */
export const SAMPLE_RATE = 24_000
export const FRAME_MS = 20
export const FRAME_SAMPLES = (SAMPLE_RATE * FRAME_MS) / 1000
