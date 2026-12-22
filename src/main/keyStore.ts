import { app, safeStorage } from 'electron'
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'

const keyFile = () => path.join(app.getPath('userData'), 'openai-key')

/** Anything else cannot be sent to OpenAI and would break the connection. */
const PRINTABLE = /^[\x21-\x7e]+$/

/** The key is encrypted by the operating system and never leaves the main process. */
export async function saveKey(key: string): Promise<void> {
  if (!PRINTABLE.test(key)) throw new Error('That does not look like a key. Copy it again from OpenAI.')
  if (!(await safeStorage.isAsyncEncryptionAvailable())) throw new Error('This computer cannot encrypt the key, so it was not saved.')
  writeFileSync(keyFile(), await safeStorage.encryptStringAsync(key), { mode: 0o600 })
}

export async function readKey(): Promise<string | null> {
  if (!existsSync(keyFile())) return null
  const { result, shouldReEncrypt } = await safeStorage.decryptStringAsync(readFileSync(keyFile()))
  if (shouldReEncrypt) await saveKey(result)
  return result
}
