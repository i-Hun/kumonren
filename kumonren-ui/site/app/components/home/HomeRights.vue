<script setup lang="ts">
// An administrator gives a server to everybody or to teams. An agent has what its file names.
const servers = ref([
  { name: 'Issue tracker', team: true, agent: true, on: true },
  { name: 'Web search', team: true, agent: true, on: true },
  { name: 'Mail', team: true, agent: false, on: true },
  { name: 'Invoices', team: false, agent: false, on: true },
])
const note = ref(
  'Invoices are only for the finance team. The file of the release agent does not name Mail.',
)

function toggle(server: (typeof servers.value)[number]) {
  server.on = !server.on
  note.value = server.on
    ? `“${server.name}” is back where it was.`
    : `“${server.name}” is off for every team, person and agent.`
}
</script>

<template>
  <section id="rights">
    <div class="wrap">
      <div class="head">
        <h2>An agent never has more rights than the person who asked</h2>
        <p>
          An administrator connects a tool server for everybody or for chosen teams and can switch
          it off for all of them at once. An agent works with the connections of the person who
          asked, and an agent that people wrote uses only the tools that its file names.
        </p>
      </div>
      <div class="win rt">
        <table>
          <thead>
            <tr>
              <th scope="col">Tool server</th>
              <th scope="col">Company</th>
              <th scope="col">Docs team</th>
              <th scope="col">Ines</th>
              <th scope="col">Release agent</th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="server in servers" :key="server.name">
              <th scope="row">{{ server.name }}</th>
              <td>
                <button
                  class="sw"
                  type="button"
                  role="switch"
                  :aria-checked="server.on"
                  :aria-label="`${server.name}, whole company`"
                  @click="toggle(server)"
                >
                  <i />
                </button>
              </td>
              <td
                v-for="(has, i) in [server.team, server.team, server.agent]"
                :key="i"
                :class="{ no: !(server.on && has) }"
              >
                <i class="has" :style="{ transitionDelay: `${i * 0.12}s` }" />
                <em>{{ server.on && has ? 'Yes' : 'No' }}</em>
              </td>
            </tr>
          </tbody>
        </table>
        <p class="wn" role="status">{{ note }}</p>
      </div>
    </div>
  </section>
</template>
