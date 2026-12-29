import { readFileSync } from 'node:fs'
import { join } from 'node:path'

export interface Agent {
  name: string
  description: string
  tools: string[]
  /** The whole `AGENT.md`, as the hub makes it from the template. */
  text: string
}

const file = 'apps/hub/src/hub/agent_templates.gleam'

/** The templates in the code of the hub. A test of the hub checks each of them. */
export function readAgents(root: string): Agent[] {
  const code = readFileSync(join(root, file), 'utf8')
  const names = /pub fn all\(\).*?\[(.*?)\]/s.exec(code)?.[1]?.match(/\w+(?=\(\))/g) ?? []
  const template =
    /Template\(\s*name: "([^"]+)",\s*description: "([^"]+)",\s*tools: \[([^\]]*)\],\s*body: "((?:[^"\\]|\\.)*)"/g
  const agents = [...code.matchAll(template)].map(([, name, description, list, body]) => {
    const tools = [...list!.matchAll(/"([^"]+)"/g)].map(([, tool]) => tool!)
    const head = `---\nname: ${name}\ndescription: ${description}\ntools: [${tools.join(', ')}]\n---\n`
    return {
      name: name!,
      description: description!,
      tools,
      text: head + body!.replace(/\\(["\\])/g, '$1'),
    }
  })
  if (!agents.length || agents.length !== names.length)
    throw new Error(`${file}: ${names.length} templates are named, ${agents.length} were read`)
  return agents
}
