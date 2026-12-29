<script setup lang="ts">
import { t } from '~/utils/i18n'

defineProps<{
  findings: { file: string; code: string; detail: string }[]
  /** What a finding about no single file is about. */
  whole?: string
}>()

const messages: Record<string, () => string> = {
  not_a_skill: () => t('library.findingNotASkill'),
  too_many_files: () => t('library.findingTooManyFiles'),
  bad_path: () => t('library.findingBadPath'),
  path_taken: () => t('library.findingPathTaken'),
  format_not_allowed: () => t('library.findingFormatNotAllowed'),
  script: () => t('library.findingScript'),
  empty_file: () => t('library.findingEmptyFile'),
  hidden_character: () => t('library.findingHiddenCharacter'),
  no_instructions: () => t('library.findingNoInstructions'),
  no_front_matter: () => t('library.findingNoFrontMatter'),
  front_matter_too_long: () => t('library.findingFrontMatterTooLong'),
  front_matter_unreadable: () => t('library.findingFrontMatterUnreadable'),
  field_missing: () => t('library.findingFieldMissing'),
  field_invalid: () => t('library.findingFieldInvalid'),
  field_unknown: () => t('library.findingFieldUnknown'),
  other_name: () => t('library.findingOtherName'),
  beside_agent: () => t('library.findingBesideAgent'),
  tool_unknown: () => t('library.findingToolUnknown'),
  image_unknown: () => t('library.findingImageUnknown'),
  size_unknown: () => t('library.findingSizeUnknown'),
  instructions_too_long: () => t('library.findingInstructionsTooLong'),
}
</script>

<template>
  <ul v-if="findings.length" class="space-y-1 text-error">
    <li v-for="(finding, index) in findings" :key="index" class="wrap-anywhere">
      <UIcon name="i-lucide-circle-alert" class="mr-1.5 inline-block size-4 align-text-bottom" />
      {{ finding.file || whole || t('library.wholeSkill') }}:
      {{
        Object.hasOwn(messages, finding.code)
          ? messages[finding.code]!()
          : finding.code.replaceAll('_', ' ')
      }}
      {{ finding.detail }}
    </li>
  </ul>
</template>
