/** The menu and the composer share one reading of the teams and models. */
export function useAgents() {
  const chat = useChatStore()
  useWhenSignedIn(chat.loadAgents)
  return computed(() => chat.agents)
}
