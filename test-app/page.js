document.body.className = location.hash.slice(1)
const $ = (id) => document.getElementById(id)

const UNPROCESSED = { echoCancellation: false, noiseSuppression: false, autoGainControl: false }
const captureScreen = ({ audio }) => navigator.mediaDevices.getDisplayMedia({ video: true, audio })

const stop = (stream) => stream.getTracks().forEach((track) => track.stop())

// Colour that Electron's own screen capture sees at each point.
async function captureColours({ points, display }) {
  const stream = await captureScreen({ audio: false })
  const video = document.createElement('video')
  video.muted = true
  video.srcObject = stream
  await video.play()
  await new Promise((resolve) => setTimeout(resolve, 1000))
  const canvas = new OffscreenCanvas(video.videoWidth, video.videoHeight)
  const context = canvas.getContext('2d')
  context.drawImage(video, 0, 0)
  stop(stream)
  return points.map(({ name, x, y }) => {
    const px = Math.round((x - display.x) / display.width * canvas.width)
    const py = Math.round((y - display.y) / display.height * canvas.height)
    return { name, rgb: [...context.getImageData(px, py, 1, 1).data.slice(0, 3)] }
  })
}

// Records system audio and reports how loud it was and its strongest frequency.
// A missing macOS permission gives an ended track and silence, never an error.
async function listen(durationMs, onLevel = () => {}) {
  const stream = await captureScreen({ audio: UNPROCESSED })
  const [track] = stream.getAudioTracks()
  if (!track) { stop(stream); return { ok: false, reason: 'no audio track' } }
  const stateAtStart = track.readyState
  if (stateAtStart === 'ended') { stop(stream); return { ok: false, stateAtStart, reason: 'audio track ended at once, permission is probably missing' } }

  const audio = new AudioContext()
  const analyser = new AnalyserNode(audio, { fftSize: 8192 })
  audio.createMediaStreamSource(new MediaStream([track])).connect(analyser)
  const wave = new Float32Array(analyser.fftSize)
  const spectrum = new Float32Array(analyser.frequencyBinCount)
  let loudest = 0
  let strongestHz = 0
  const end = performance.now() + durationMs
  while (performance.now() < end) {
    await new Promise((resolve) => setTimeout(resolve, 100))
    analyser.getFloatTimeDomainData(wave)
    const level = Math.sqrt(wave.reduce((sum, v) => sum + v * v, 0) / wave.length)
    onLevel(level)
    if (level > loudest) {
      loudest = level
      analyser.getFloatFrequencyData(spectrum)
      strongestHz = Math.round(spectrum.indexOf(Math.max(...spectrum)) * audio.sampleRate / analyser.fftSize)
    }
  }
  const result = { ok: loudest > 0.0005, stateAtStart, stateAtEnd: track.readyState, loudest: Number(loudest.toFixed(4)), strongestHz }
  stop(stream)
  await audio.close()
  return result
}

$('listen').onclick = async () => {
  $('audio-result').textContent = 'Listening...'
  try {
    const result = await listen(10_000, (level) => { $('level').value = level })
    $('audio-result').textContent = result.ok ? 'Works. Sound was captured.' : `Nothing captured: ${result.reason ?? 'only silence'}`
  } catch (error) {
    $('audio-result').textContent = `Failed: ${error.message}`
  }
}

const CHECKS = ['speed', 'words']
const setDisabled = (disabled) => CHECKS.forEach((name) => { $(name).disabled = disabled })

for (const name of CHECKS) {
  $(name).onclick = async () => {
    setDisabled(true)
    $('speed-result').textContent = 'Starting...\n'
    try {
      await window.right.measure(name, $('key').value.trim())
    } catch (error) {
      $('speed-result').textContent += `Failed: ${error.message}`
    }
    $('key').value = ''
    setDisabled(false)
  }
}
window.right.onProgress((line) => { $('speed-result').textContent += line + '\n' })
$('close').onclick = () => window.close()
