<script setup lang="ts">
import { language, t } from '~/utils/i18n'

const session = useSessionStore()

function change(event: Event) {
  const field = event.target as HTMLSelectElement
  const choice = field.value
  field.value = session.preference ?? ''
  if (choice === 'en' || choice === 'ru') void session.chooseLanguage(choice)
}
</script>

<template>
  <div class="grid gap-2">
    <label class="flex flex-wrap items-center justify-between gap-2 text-sm font-medium">
      {{ t('shell.language') }}
      <select
        class="min-w-0 rounded-md border border-default bg-default px-2 py-1.5"
        :value="session.preference ?? ''"
        :disabled="session.savingLanguage"
        @change="change"
      >
        <option v-if="!session.preference" disabled hidden value="">
          {{ t(`shell.${language()}`) }}
        </option>
        <option lang="en" value="en">{{ t('shell.en') }}</option>
        <option lang="ru" value="ru">{{ t('shell.ru') }}</option>
      </select>
    </label>
    <ErrorNote v-if="session.languageFailure" :text="problemText(session.languageFailure)" />
  </div>
</template>
