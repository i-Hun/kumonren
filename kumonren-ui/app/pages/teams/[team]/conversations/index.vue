<script setup lang="ts">
import { t } from '~/utils/i18n'
import { teamPath } from '~/utils/teamSpace'

const team = String(useRoute().params.team)
useHead({ title: () => `${t('chat.conversations')} · Kumonren` })
</script>

<template>
  <PageFrame :title="t('chat.conversations')" large>
    <template #action>
      <UButton :to="teamPath(team, 'conversations/new')" icon="i-lucide-plus">
        {{ t('chat.newConversation') }}
      </UButton>
    </template>
    <ConversationList :team="team" class="mx-4 mt-6 max-w-column overflow-y-auto md:mx-8" />
  </PageFrame>
</template>
