// Runs on the audio thread. Mixes to mono and hands over fixed-size 16-bit frames.
class PcmWorklet extends AudioWorkletProcessor {
  constructor({ processorOptions }) {
    super()
    this.frame = new Int16Array(processorOptions.frameSamples)
    this.filled = 0
  }

  process([channels]) {
    const length = channels[0]?.length ?? 0
    for (let i = 0; i < length; i++) {
      let sum = 0
      for (const channel of channels) sum += channel[i]
      const sample = Math.max(-1, Math.min(1, sum / channels.length))
      this.frame[this.filled++] = sample * 32767
      if (this.filled === this.frame.length) {
        this.port.postMessage(this.frame)
        this.filled = 0
      }
    }
    return true
  }
}

registerProcessor('pcm-worklet', PcmWorklet)
