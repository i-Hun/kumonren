<script setup lang="ts">
const compose = `git clone ${repository}
cd kumonren
./deploy/compose/up.sh`
const helm = `helm install kumonren \\
  oci://ghcr.io/i-hun/charts/kumonren \\
  --version 0.2.0 --namespace kumonren`
</script>

<template>
  <section id="run">
    <div class="wrap">
      <h2>Run it on your own servers</h2>
      <div class="runs">
        <div>
          <h3>On one computer, with Docker</h3>
          <CommandBlock :command="compose" />
          <p>
            You need Linux 6.2 or newer and Docker 28 with Compose. It starts with a stand-in model,
            so you can look around without a key.
          </p>
        </div>
        <div>
          <h3>In Kubernetes, with Helm</h3>
          <CommandBlock :command="helm" />
          <p>
            Prepare the namespace, a Secret, PostgreSQL 18 and an S3 bucket or a directory in an
            existing one. Give the storage key list, read, write and delete rights in that location.
            Bucket-wide readers can still see the files; exclude the directory from lifecycle
            expiration.
            <NuxtLink to="/docs/guide/install#object-storage">Read the install guide</NuxtLink>
          </p>
        </div>
      </div>
      <div class="next">
        <h3>This is early software</h3>
        <p>
          The scenes on this page are drawn examples of features on the main branch. Slack, Teams,
          Telegram, Discord and WhatsApp have been tested only against stand-ins so far.
        </p>
      </div>
    </div>
  </section>
</template>
