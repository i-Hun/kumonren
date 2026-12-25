# ADR-0068: Sandbox image and size per agent of a team

Status: proposed 2026-12-24, together with its code. Builds on [ADR-0059](0059-agent-is-one-text-file.md). Needed by [#287](https://github.com/i-Hun/kumonren/issues/287).

## Context

An installation has one sandbox image and one limit of processors and memory. An agent that works with data needs other tools than one that works with a cluster, and a team should not have to rebuild the platform for it.

## Decision

1. **The operator lists what agents may ask for**, besides the default image and limits: images pinned by digest and sizes of processors and memory, each under a short name. On Docker these are `SANDBOX_IMAGES` and `SANDBOX_SIZES`, in the chart `launcher.sandbox.images` and `launcher.sandbox.sizes`.
2. **An agent file names at most one of each**, in `image` and `size`. A name that the installation does not offer stops the check of the file.
3. **Only names travel.** The hub tells the launcher the names with the hosts of an operation. Only the launcher knows what a name stands for, so a caller still cannot bring an image or a limit of its own.
4. **Nothing falls back.** A name that was taken off the list refuses the operation. So does a sandbox that was made with another image or size than the one asked for.
5. **An agent that names none asks for nothing.** It uses the sandbox as it is, and a sandbox that it starts gets the defaults.
6. **The disk.** Every listed image runs as the default one does: user 10001, `bash`, files under `/sandbox`.
   - On Kubernetes a stopped sandbox starts a new pod on the same disk, so it works with the next image and size. A running one is refused (`other_image`, `other_size`) until it stops.
   - On Docker OpenShell fixes both when it makes the sandbox, and removing it removes the files. Such a sandbox is refused for good to an agent that names another.
7. **The admission policy of the chart** allows a listed image and limits only under the label with its name, so lists change with the policy.

A conversation of a team gets a new disk for every turn, so each agent works there in its own image. A person has one sandbox for all their conversations: on Docker, an agent with an image cannot use a disk that was made without it.

## Rejected

- **A disk for each image.** A person would find other files in a conversation with another agent.
- **Replace the sandbox on Docker** when the image differs. It would delete the files.
- **Stop a running sandbox on Kubernetes** to change its image. It would end the commands of other conversations.
- **The image in the agent file itself.** Whoever writes the file would choose what runs.

## Consequences

The operator builds and publishes the images; the platform builds none and has no catalogue of them. The size of a disk stays one for the installation. Upgrade the launcher before the hub, and roll it back after the hub: an older launcher ignores the names and runs the defaults.
