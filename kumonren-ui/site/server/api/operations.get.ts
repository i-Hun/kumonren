import { readApi } from '../../content/api'

export default defineEventHandler(() => readApi(useRuntimeConfig().repositoryRoot))
