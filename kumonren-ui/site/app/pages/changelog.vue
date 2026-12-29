<script setup lang="ts">
import '~/assets/css/pages.css'

useSeoMeta({ title: 'Changelog, Kumonren', ogTitle: 'Kumonren changelog' })
const { data: versions, error } = await useFetch('/api/changelog', { key: 'changelog' })
if (error.value) throw createError(error.value)

const day = new Intl.DateTimeFormat('en-GB', { dateStyle: 'long', timeZone: 'UTC' })
const written = (date: string) => day.format(new Date(date))
</script>

<template>
  <main id="main" class="wrap sheet">
    <h1>Changelog</h1>
    <p class="lead-in">
      The pull requests that the history of the main branch names. A version is a tag with its
      images and Helm chart.
    </p>
    <p v-if="versions?.length === 0">No pull requests are recorded in this history.</p>
    <section v-for="{ tag, date, days } in versions" :key="tag" class="version">
      <h2 :id="tag || 'unreleased'">
        <template v-if="tag">{{ tag.slice(1) }}</template>
        <template v-else>Not released yet</template>
      </h2>
      <p v-if="tag">
        {{ written(date) }}. <a :href="`${repository}/tree/${tag}`">Source of this version</a>
      </p>
      <div v-for="one in days" :key="one.date" class="day">
        <h3>{{ written(one.date) }}</h3>
        <ul>
          <li v-for="{ number, title } in one.changes" :key="number">
            <span :lang="/[а-я]/i.test(title) ? 'ru' : undefined">{{ title }}</span>
            <a
              :href="`${repository}/pull/${number}`"
              :aria-label="`Pull request ${number}: ${title}`"
              >#{{ number }}</a
            >
          </li>
        </ul>
      </div>
    </section>
  </main>
</template>
