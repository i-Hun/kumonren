// A stand-in for the model and for the receiver of `send`, with replies that suit a
// picture. The words of the person choose the reply.
import { createServer, type IncomingMessage } from 'node:http'

interface Message {
  role: string
  content: string | { text?: string }[]
}

const links = `I checked 318 pages. Nine links lead nowhere, and I can fix all of them.

| Part | Pages | Dead links |
|:--|--:|--:|
| Guides | 96 | 2 |
| API pages | 140 | 0 |
| Blog | 54 | 7 |
| Images | 28 | 0 |

Most of them are in old blog posts that still name the former address of the site.`

const announcement = 'The docs have a new address: https://docs.example. Old links go on to work.'

const text = ({ content }: Message) =>
  typeof content === 'string' ? content : content.map((part) => part.text ?? '').join('')

function reply(messages: Message[]): { content?: string; send?: string } {
  // The engine adds its status line in the role of the user.
  const last = messages.findLastIndex(
    (message) => message.role === 'user' && !text(message).startsWith('[status line'),
  )
  const asked = text(messages[last]!)
  const answered = messages.slice(last).some(({ role }) => role === 'tool')
  if (asked.includes('new address')) return answered ? { content: 'Sent.' } : { send: announcement }
  if (asked.includes('dead links')) return { content: links }
  return { content: 'Done. The list is complete, and nothing in it needs a decision from you.' }
}

async function read(request: IncomingMessage): Promise<string> {
  let body = ''
  for await (const piece of request) body += piece
  return body
}

createServer(async (request, response) => {
  const body = await read(request)
  if (request.url !== '/v1/chat/completions') {
    response.writeHead(200, { 'content-type': 'application/json' }).end('{}')
    return
  }
  const { model, messages } = JSON.parse(body) as { model: string; messages: Message[] }
  const { content, send } = reply(messages)
  const call = { name: 'send', arguments: JSON.stringify({ text: send }) }
  const delta = send
    ? { tool_calls: [{ index: 0, id: 'call-1', type: 'function', function: call }] }
    : { content }
  const chunks = [
    { choices: [{ index: 0, delta, finish_reason: null }] },
    { choices: [{ index: 0, delta: {}, finish_reason: send ? 'tool_calls' : 'stop' }] },
    {
      choices: [],
      usage: { prompt_tokens: 2400, completion_tokens: 180, total_tokens: 2580 },
    },
  ]
  response.writeHead(200, { 'content-type': 'text/event-stream' })
  for (const chunk of chunks) response.write(`data: ${JSON.stringify({ model, ...chunk })}\n\n`)
  response.end('data: [DONE]\n\n')
}).listen(8080)
