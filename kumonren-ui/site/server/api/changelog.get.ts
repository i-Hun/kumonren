import { readChangelog } from '../../content/changelog'

export default defineEventHandler(() => readChangelog(useRuntimeConfig().repositoryRoot))
