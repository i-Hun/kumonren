<script setup lang="ts">
const { step, still, replay } = useStory(useTemplateRef('scene'), [0.7, 2.6, 3.2, 4.2])
</script>

<template>
  <section id="channels" ref="scene">
    <div class="wrap">
      <div class="head">
        <h2>Ask and approve in the chat your company already uses</h2>
        <p>
          Connect one chat: Mattermost, Slack, Teams, Telegram, Discord or WhatsApp. The same agent
          also answers on the web and in code editors. A question that waits for you can be answered
          in the chat or on the web.
        </p>
      </div>
      <div class="ch">
        <div class="win chat">
          <div class="wt">
            <b>Mattermost</b>
            <button v-if="!still" class="rp" type="button" @click="replay">Replay</button>
          </div>
          <div class="ms">
            <p class="m" :class="{ on: step >= 1 }">
              <b>Kumonren</b>Allow delete_files? 12 old drafts in the shared folder. Reply “approve
              4F2K” or “deny 4F2K”.
            </p>
            <p class="m y" :class="{ on: step >= 2 }"><b>Ines</b>approve 4F2K</p>
            <p class="m" :class="{ on: step >= 4 }"><b>Kumonren</b>Approved. 12 files deleted.</p>
          </div>
        </div>
        <div class="win web">
          <div class="wt"><b>Kumonren on the web</b></div>
          <div class="jb">
            <b>Remove old drafts</b>
            <StatusLabel v-if="step === 4" state="done">Done</StatusLabel>
            <StatusLabel v-else-if="step === 1 || step === 2" state="ask">
              Waiting for you
            </StatusLabel>
            <StatusLabel v-else state="run">Working</StatusLabel>
          </div>
          <p class="wn">Both places show the same work.</p>
        </div>
      </div>
    </div>
  </section>
</template>
