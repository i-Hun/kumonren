[![Kumonren. Run AI agents for your whole company. Open source, on your own servers.](docs/brand/readme.svg)](https://i-hun.github.io/kumonren/)

[![Site](https://github.com/i-Hun/kumonren/actions/workflows/pages.yml/badge.svg?branch=main)](https://github.com/i-Hun/kumonren/actions/workflows/pages.yml)
[![Version](https://img.shields.io/github/v/tag/i-Hun/kumonren?label=version)](https://github.com/i-Hun/kumonren/tags)
[![License](https://img.shields.io/github/license/i-Hun/kumonren)](LICENSE)

Kumonren is an open-source agent harness for companies, written in Gleam. Every person gets an agent with memory, every team gets a shared one, and the company controls rights, actions and spending. It runs on your own Kubernetes, or on one computer with Docker. Apache-2.0, no paid edition.

[Site](https://i-hun.github.io/kumonren/) · [Documentation](https://i-hun.github.io/kumonren/docs/) · [Discussions](https://github.com/i-Hun/kumonren/discussions)

**This is early software.** Interfaces still change.

[![A conversation with a table of dead links. Below it a red frame asks “Allow send?” with the text of the message and the buttons Deny and Approve.](https://i-hun.github.io/kumonren/pictures/conversation.png)](https://i-hun.github.io/kumonren/screens/)

With [autonomy](docs/guide/operator.md#autonomy) set to `read`, as in this picture, the agent shows the exact text and waits before it sends anything. In this checkout, personal agents ask only before critical actions by default.

Work of people and agents is on boards:

[![A board with the columns Drafts, To do, Running, Blocked, Review and Done. Two cards wait in Review.](https://i-hun.github.io/kumonren/pictures/board.png)](https://i-hun.github.io/kumonren/screens/)

## Run it

You need Git, Docker 28 with Compose, and Linux 6.2 or newer. The first build takes several minutes.

```sh
git clone https://github.com/i-Hun/kumonren && cd kumonren
./deploy/compose/up.sh      # builds and starts everything
./deploy/compose/smoke.sh   # sends messages and checks the answers
./deploy/compose/sandbox-smoke.sh   # tries what a sandbox allows; needs jq and Python 3
```

Open <http://localhost:4000/app/> and sign in with `KUMONREN_TOKEN` from `deploy/compose/.env`. The hub listens on this computer only, and a session ends after 30 idle minutes. Without a key a stand-in model compares two [example reports](deploy/compose/reports). Put a [model](docs/guide/operator.md#models) of your own into `.env` and run `up.sh` again to get your personal agent.

The same in a throwaway Kubernetes cluster, with kind, kubectl, Helm and jq:

```sh
./deploy/kind/up.sh         # creates the cluster, builds and installs the chart
./deploy/kind/smoke.sh      # checks the hub and the sandboxes
```

For a real cluster, prepare the namespace and the Secret that [values.yaml](deploy/helm/kumonren/values.yaml) describes, PostgreSQL 18 and [an S3 bucket or a directory in an existing one](docs/guide/install.md#object-storage). Then install the published chart (linux/amd64):

```sh
helm install kumonren oci://ghcr.io/i-hun/charts/kumonren --version 0.2.0 --namespace kumonren
```

The personal agent then answers, without commands or files. To compare your own reports instead, set `hub.reportsConfigMap`. Commands and files need `launcher.enabled`, an administrator policy and a network plugin that enforces NetworkPolicy: follow the [install guide](docs/guide/install.md#in-kubernetes). Releases before 0.2.0 have the old name of the product and cannot be upgraded.

## Take part

[Contributing](CONTRIBUTING.md) says how to build, test and propose a change. Report a vulnerability [privately](SECURITY.md).

## Read

- [Architecture](docs/ARCHITECTURE.md): parts, trust borders and main flow.
- [Operator and user guides](docs/guide/README.md).
- [Backup and restore](docs/BACKUP.md).
