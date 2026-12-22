import { FRAME_SAMPLES, SAMPLE_RATE } from '../shared/audio.ts'
import type { Source } from '../shared/types.ts'

const SYSTEM_AUDIO_HELP = navigator.userAgent.includes('Windows')
  ? 'Right cannot hear the system audio. Check that speakers or headphones are connected, then try again.'
  : 'Right cannot hear the system audio. Open System Settings, Privacy & Security, Screen & System Audio Recording, turn it on for this app, then reopen Right.'

// Clean sound straight from the computer. The usual call filters would only damage it.
const UNPROCESSED = { echoCancellation: false, noiseSuppression: false, autoGainControl: false }

const openStream = (source: Source) =>
  source === 'system'
    ? navigator.mediaDevices.getDisplayMedia({ video: true, audio: UNPROCESSED })
    : navigator.mediaDevices.getUserMedia({ audio: true })

/** Starts sending one source to the main process. Returns a function that stops it. */
export async function startCapture(source: Source, onLost: (reason: string) => void): Promise<() => void> {
  const stream = await openStream(source)
  const stopTracks = () => stream.getTracks().forEach((track) => track.stop())
  const [track] = stream.getAudioTracks()
  // A missing macOS permission gives a dead track, never an error.
  if (!track || track.readyState === 'ended') {
    stopTracks()
    throw new Error(source === 'system' ? SYSTEM_AUDIO_HELP : 'Right cannot hear the microphone.')
  }

  const context = new AudioContext({ sampleRate: SAMPLE_RATE })
  await context.audioWorklet.addModule('pcm-worklet.js')
  const worklet = new AudioWorkletNode(context, 'pcm-worklet', {
    numberOfOutputs: 0,
    processorOptions: { frameSamples: FRAME_SAMPLES }
  })
  worklet.port.onmessage = ({ data }) => window.right.sendAudio(source, data)
  context.createMediaStreamSource(new MediaStream([track])).connect(worklet)

  const stop = () => {
    stopTracks()
    void context.close()
  }
  track.onended = () => {
    stop()
    onLost(source === 'system' ? 'System audio stopped. Turn it on again.' : 'The microphone stopped. Turn it on again.')
  }
  return stop
}
