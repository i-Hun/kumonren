import { llms } from '../../content/docs'

export default defineEventHandler((event) => {
  setHeader(event, 'content-type', 'text/plain; charset=utf-8')
  return llms(siteDocs(), useRuntimeConfig().public.url)
})
