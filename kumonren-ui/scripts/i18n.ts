import { readdirSync, readFileSync } from 'node:fs'
import { createParser } from '@intlify/message-compiler'
import { parse, NodeTypes, type TemplateChildNode } from '@vue/compiler-dom'
import { parse as parseComponent } from 'vue/compiler-sfc'
import ts from 'typescript'

type Catalog = Record<string, string>

function parameters(message: string) {
  const { body } = createParser().parse(message)
  const forms = new Set<string>()
  for (const branch of 'cases' in body ? body.cases : [body]) {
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

export function checkCatalogs(en: Catalog, ru: Catalog) {
  const errors: string[] = []
  for (const key of new Set([...Object.keys(en), ...Object.keys(ru)])) {
    const one = en[key]
    const other = ru[key]
    if (!one?.trim() || !other?.trim()) {
      errors.push(`${key}: missing ${one?.trim() ? 'ru' : 'en'} message`)
      continue
    }
    try {
      const left = parameters(one)
      const right = parameters(other)
      if (left !== right) errors.push(`${key}: placeholders differ: en [${left}], ru [${right}]`)
    } catch (error) {
      errors.push(`${key}: ${error}`)
    }
  }
  return errors
}

const visible =
  /^(title|label|description|placeholder|alt|text|hint|caption|summary|message|empty|help|aria-label|aria-description|aria-valuetext)$/
const displayName = /(?:Label|Title|Message|Placeholder|Caption|Hint)$/
const words = /\p{L}/u
// Identifiers and command fragments shown verbatim so they can be copied.
const protocol = ['Kumonren', 'link', 'split_task', 'key-', '/t/team/key-…']

export function checkSource(file: string, source: string, catalog?: Catalog) {
  const errors: string[] = []
  function literal(text: string, line: number) {
    const value = text.trim()
    if (words.test(value) && !protocol.includes(value))
      errors.push(`${file}:${line}: untranslated: ${value}`)
  }

  function script(code: string, start: number, displayed = false) {
    const ast = ts.createSourceFile(file, code, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
    function visit(node: ts.Node) {
      if (ts.isTypeNode(node) || ts.isImportDeclaration(node)) return
      if (ts.isPropertyAssignment(node) && ['ui', 'rel', 'class'].includes(node.name.getText(ast)))
        return
      if (ts.isCallExpression(node) && ['t', '$t'].includes(node.expression.getText(ast))) {
        const key = node.arguments[0]
        if (catalog && key && ts.isStringLiteralLike(key) && !Object.hasOwn(catalog, key.text)) {
          errors.push(
            `${file}:${start + ast.getLineAndCharacterOfPosition(key.getStart()).line}: missing ${key.text}`,
          )
        }
        for (const arg of node.arguments.slice(1)) visit(arg)
        return
      }
      if (ts.isStringLiteralLike(node) || ts.isTemplateExpression(node)) {
        const text = ts.isTemplateExpression(node)
          ? [node.head.text, ...node.templateSpans.map((part) => part.literal.text)].join(' ')
          : node.text
        const parent = node.parent
        if (
          ts.isBinaryExpression(parent) &&
          [
            ts.SyntaxKind.EqualsEqualsEqualsToken,
            ts.SyntaxKind.ExclamationEqualsEqualsToken,
          ].includes(parent.operatorToken.kind)
        )
          return
        if (ts.isNewExpression(parent) && parent.expression.getText(ast) === 'Error') return
        const target =
          (ts.isPropertyAssignment(parent) || ts.isVariableDeclaration(parent)) &&
          parent.initializer === node
            ? parent.name.getText(ast)
            : ts.isBinaryExpression(parent) &&
                parent.operatorToken.kind === ts.SyntaxKind.EqualsToken
              ? parent.left.getText(ast).replace(/\.value$/, '')
              : ''
        // A failure can also be a machine code selected by a translated switch.
        const assigned =
          visible.test(target) ||
          displayName.test(target) ||
          (/^(problem|failure|notice)$/.test(target) && !/^[a-z_]+$/.test(text))
        const result =
          ts.isConditionalExpression(parent) ||
          ts.isReturnStatement(parent) ||
          ts.isArrowFunction(parent)
        const phrase =
          (/\b\p{L}+[,.:!?]?\s+\p{L}+/u.test(text) && !/[-:/[\]]/.test(text)) ||
          /^[A-Z][a-z]+\s+[a-z]+/.test(text) ||
          /[А-Яа-яЁё]/.test(text)
        const ui =
          displayed &&
          !ts.isCallExpression(parent) &&
          (!ts.isBinaryExpression(parent) ||
            parent.operatorToken.kind === ts.SyntaxKind.QuestionQuestionToken) &&
          !ts.isPropertyAssignment(parent)
        if (assigned || ui || phrase || (result && /^[A-ZА-ЯЁ][a-zа-яё]/.test(text))) {
          literal(text, start + ast.getLineAndCharacterOfPosition(node.getStart()).line)
        }
      }
      ts.forEachChild(node, visit)
    }
    visit(ast)
  }

  function template(node: TemplateChildNode, start: number) {
    const line = start + node.loc.start.line
    if (node.type === NodeTypes.TEXT) literal(node.content, line)
    if (node.type === NodeTypes.INTERPOLATION) script(`(${node.content.loc.source})`, line, true)
    if (node.type !== NodeTypes.ELEMENT) return
    for (const prop of node.props) {
      if (prop.type === NodeTypes.ATTRIBUTE) {
        if (prop.value && visible.test(prop.name))
          literal(prop.value.content, start + prop.loc.start.line)
      } else if (
        prop.exp &&
        prop.name === 'bind' &&
        !['ui', 'class'].includes(prop.arg?.loc.source ?? '')
      ) {
        script(
          `(${prop.exp.loc.source})`,
          start + prop.loc.start.line,
          visible.test(prop.arg?.loc.source ?? ''),
        )
      }
    }
    for (const child of node.children) template(child, start)
  }

  if (file.endsWith('.vue')) {
    const { descriptor } = parseComponent(source, { filename: file })
    for (const block of [descriptor.scriptSetup, descriptor.script]) {
      if (block) script(block.content, block.loc.start.line)
    }
    if (descriptor.template) {
      const block = descriptor.template
      for (const node of parse(block.content).children) template(node, block.loc.start.line - 1)
    }
  } else script(source, 1)
  return errors
}

function catalog(locale: string) {
  const result: Catalog = {}
  function collect(prefix: string, object: Record<string, unknown>) {
    for (const [name, value] of Object.entries(object)) {
      const key = `${prefix}${name}`
      if (value && typeof value === 'object') collect(`${key}.`, value as Record<string, unknown>)
      else {
        if (typeof value !== 'string' || Object.hasOwn(result, key))
          throw new Error(`${locale}: invalid or duplicate ${key}`)
        result[key] = value
      }
    }
  }
  const directory = `i18n/locales/${locale}`
  for (const path of readdirSync(directory)) {
    if (path.endsWith('.json'))
      collect('', JSON.parse(readFileSync(`${directory}/${path}`, 'utf8')))
  }
  return result
}

if (import.meta.main) {
  const en = catalog('en')
  const errors = checkCatalogs(en, catalog('ru'))
  for (const file of readdirSync('app', { recursive: true, encoding: 'utf8' })) {
    if (!/\.(ts|vue)$/.test(file) || file.endsWith('.d.ts')) continue
    errors.push(...checkSource(file, readFileSync(`app/${file}`, 'utf8'), en))
  }
  if (errors.length) {
    console.error(errors.join('\n'))
    process.exitCode = 1
  } else console.log(`English and Russian: ${Object.keys(en).length} messages checked`)
}
