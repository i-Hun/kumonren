import type { paths } from '~/types/api'

export type ThreadDestination =
  paths['/api/v1/thread-destinations']['get']['responses'][200]['content']['application/json']['destinations'][number]

/** A thread as a person knows it: the channel by its name, the thread by its id. */
export function destinationText(destination: ThreadDestination): string {
  const channel = destination.channel_name || destination.channel
  return `${channel} · ${destination.thread} (${destination.chat})`
}
