import type { paths } from '~/types/api'
import { dateTime } from './dateTime'
import { t } from './i18n'

type Listed = paths['/api/v1/machines']['get']['responses'][200]['content']['application/json']
export type Machine = Listed['machines'][number]

export const machineName = ({ name }: Machine) => name || t('admin.machineUnnamed')

/** When its connector asked the hub last. */
export const machineSeen = ({ seen_at }: Machine) =>
  seen_at ? t('admin.machineSeen', { time: dateTime(seen_at) }) : t('admin.machineNeverSeen')
