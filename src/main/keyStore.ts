import { app, safeStorage } from 'electron'
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'

const keyFile = () => path.join(app.getPath('userData'), 'openai-key')

/** Anything else cannot be sent to OpenAI and would break the connection. */
const PRINTABLE = /^[\x21-\x7e]+$/

/** The key is encrypted by the operating system and never leaves the main process. */
export function saveKey(key: string): void {
  if (!PRINTABLE.test(key)) throw new Error('That does not look like a key. Copy it again from OpenAI.')
  if (!safeStorage.isEncryptionAvailable()) throw new Error('This computer cannot encrypt the key, so it was not saved.')
  writeFileSync(keyFile(), safeStorage.encryptString(key), { mode: 0o600 })
}

export function readKey(): string | null {
  return existsSync(keyFile()) ? safeStorage.decryptString(readFileSync(keyFile())) : null
}
