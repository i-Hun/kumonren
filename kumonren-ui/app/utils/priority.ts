import { t } from './i18n'

/** How urgent a card is, from the lowest. A higher one starts first. */
export const priorities = ['low', 'normal', 'high', 'urgent'] as const
export type Priority = (typeof priorities)[number]

/** The priority as a card shows it. */
export function priorityName(priority: Priority): string {
  switch (priority) {
    case 'low':
      return t('boardTools.badgeLow')
    case 'normal':
      return t('boardTools.badgeNormal')
    case 'high':
      return t('boardTools.badgeHigh')
    case 'urgent':
      return t('boardTools.badgeUrgent')
  }
}

const choiceNames = {
  low: () => t('boardTools.priorityLow'),
  normal: () => t('boardTools.priorityNormal'),
  high: () => t('boardTools.priorityHigh'),
  urgent: () => t('boardTools.priorityUrgent'),
}

export const priorityItems = priorities.map((value) => ({
  value,
  get label() {
    return choiceNames[value]()
  },
}))
