import { language } from './i18n'

/** A moment in the time zone of the reader. */
export function dateTime(time: string): string {
  return new Date(time).toLocaleString(language(), { dateStyle: 'medium', timeStyle: 'short' })
}
