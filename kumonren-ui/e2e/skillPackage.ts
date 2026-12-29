import { gzipSync } from 'node:zlib'

function entry(path: string, text: string): Buffer {
  const body = Buffer.from(text)
  const header = Buffer.alloc(512)
  header.write(path, 0)
  header.write('0000644\0', 100)
  header.write(`${body.length.toString(8).padStart(11, '0')}\0`, 124)
  header.write('        ', 148)
  header.write('0', 156)
  header.write('ustar\0' + '00', 257)
  const sum = header.reduce((all, byte) => all + byte, 0)
  header.write(`${sum.toString(8).padStart(6, '0')}\0 `, 148)
  return Buffer.concat([header, body, Buffer.alloc((512 - (body.length % 512)) % 512)])
}

/** A plugin with one skill, a script, a server to run and a remote one, as tar.gz. */
export function skillPackage(name: string) {
  const files: [string, string][] = [
    [
      '.mcp.json',
      JSON.stringify({
        mcpServers: { docs: { url: 'https://mcp.example.com/mcp' }, run: { command: 'sh' } },
      }),
    ],
    [`skills/${name}/SKILL.md`, `---\nname: ${name}\ndescription: Does it.\n---\nSteps.\n`],
    [`skills/${name}/scripts/run.sh`, 'echo\n'],
  ]
  return {
    name: 'kit.tar.gz',
    mimeType: 'application/gzip',
    buffer: gzipSync(
      Buffer.concat([...files.map(([path, text]) => entry(path, text)), Buffer.alloc(1024)]),
    ),
  }
}
