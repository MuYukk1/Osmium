import fs from 'fs'
import path from 'path'
import { createHash } from 'crypto'
import { fileURLToPath, pathToFileURL } from 'url'

export function prepareTerminalShortcuts(project: string): void {
  const tools = path.join(project, '.dart_tool')
  const config = path.join(tools, 'package_config.json')
  if (!fs.existsSync(config)) return
  const packages = JSON.parse(fs.readFileSync(config, 'utf8'))
  const terminal = packages.packages.find((entry: { name: string }) => entry.name === 'xterm')
  if (!terminal) return
  const folder = 'osmium_ohos/xterm-4.0.0'
  const target = path.join(tools, folder)
  if (terminal.rootUri === folder) return
  const source = fileURLToPath(new URL(terminal.rootUri, pathToFileURL(config)))
  const shortcuts = 'lib/src/ui/shortcut/shortcuts.dart'
  const contents = fs.readFileSync(path.join(source, shortcuts), 'utf8').replace(/\r\n/g, '\n')
  const digest = createHash('sha256').update(contents).digest('hex')
  if (digest !== '1717362ba5a0fa1443ed342285c508c24ec711708944be2e5b7699e3bc15f2d9') return
  const adapted = contents.replace(/  switch \(defaultTargetPlatform\) \{[\s\S]*?\n  \}/,
    '  if (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS) {\n' +
    '    return _defaultAppleShortcuts;\n' +
    '  }\n' +
    '  return _defaultShortcuts;')
  fs.mkdirSync(target, { recursive: true })
  fs.cpSync(path.join(source, 'lib'), path.join(target, 'lib'), { recursive: true })
  for (const name of ['pubspec.yaml', 'LICENSE']) {
    fs.copyFileSync(path.join(source, name), path.join(target, name))
  }
  fs.writeFileSync(path.join(target, shortcuts), adapted)
  terminal.rootUri = folder
  fs.writeFileSync(config, JSON.stringify(packages, null, 2) + '\n')
}
