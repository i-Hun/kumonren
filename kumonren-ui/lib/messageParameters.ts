import { createParser, type ResourceNode } from '@intlify/message-compiler'

const parser = createParser({
  location: false,
  onError(error) {
    throw error
  },
})

export function parseMessage(source: string): ResourceNode {
  return parser.parse(source)
}

export function messageForms({ body }: ResourceNode) {
  return 'cases' in body ? body.cases : [body]
}

export function messageParameters(message: ResourceNode) {
  const forms = new Set<string>()
  for (const branch of messageForms(message)) {
    const names = new Set<string>()
    for (const item of branch.items) {
      if ('index' in item) names.add(String(item.index))
      if ('key' in item && typeof item.key === 'string') names.add(item.key)
    }
    forms.add([...names].sort().join(', '))
  }
  if (forms.size !== 1) throw new Error('placeholders differ between plural forms')
  return [...forms][0]
}
