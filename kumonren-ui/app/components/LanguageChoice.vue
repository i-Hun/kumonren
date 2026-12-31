<script setup lang="ts">
import { language, languageName, t } from '~/utils/i18n'

const session = useSessionStore()

function change(event: Event) {
  const field = event.target as HTMLSelectElement
  const choice = field.value
  field.value = session.languageChoice
  void session.chooseLanguage(choice)
}
</script>

<template>
  <div class="grid gap-2">
    <label class="flex flex-wrap items-center justify-between gap-2 text-sm font-medium">
      {{ t('shell.language') }}
      <select
        class="min-w-0 rounded-md border border-default bg-default px-2 py-1.5"
        :value="session.languageChoice"
        :disabled="session.savingLanguage"
        @change="change"
      >
        <option v-if="!session.languageChoice" disabled hidden value="">
          {{ languageName(language()) }}
        </option>
        <option lang="en" value="en">{{ languageName('en') }}</option>
        <option lang="ru" value="ru">{{ languageName('ru') }}</option>
        <option v-if="session.pack" :lang="session.pack.locale" :value="session.pack.locale">
          {{ session.pack.name }}
        </option>
      </select>
    </label>
    <ErrorNote v-if="session.languageFailure" :text="problemText(session.languageFailure)" />
  </div>
</template>
