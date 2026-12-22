// macOS gives permissions to whatever started a program. Opening the app through `open`
// makes it ask for itself, instead of failing under a terminal that may not ask.
import electron from 'electron'
import { spawn } from 'node:child_process'
import path from 'node:path'

const project = path.join(import.meta.dirname, '..')
const extra = process.argv.slice(2)
const [command, args] = process.platform === 'darwin'
  ? ['open', ['-n', '-a', path.resolve(electron, '../../..'), '--args', project, ...extra]]
  : [electron, [project, ...extra]]
spawn(command, args, { stdio: 'inherit' }).on('exit', (code) => process.exit(code ?? 0))
