# Model providers in the web

An administrator opens **Model providers**, adds the provider, names its models with their prices, presses **Test** and saves. A model may cost 0 only at a private address, such as your own computer; spending limits then count nothing for it. People can choose the model at once, as `<provider>/<model>`. The models of the [configuration](operator.md) stay as they are.

## Which model starts a chat?

For a new conversation or bot direct message, an explicit choice wins. Otherwise the hub uses the person’s or team’s **Chat** setting. If either choice is unavailable, the hub refuses the message rather than switching models.

With neither choice, the hub takes the first model in this order:

1. `KUMONREN_MODEL`, then additional models in the order listed in `KUMONREN_ADDITIONAL_MODELS`. The setup placeholder `connect-a-model` does not count.
2. Available web providers in the order they were added, with each provider’s models in the order last saved. Editing a provider or rotating its key keeps its place. Removing and adding it again puts it last.

If there is no real model, connect one first. Existing conversations keep their model.

## What the installation needs

| For | Needs |
|---|---|
| Anthropic, OpenAI or a server with the chat completions of OpenAI, with a key | nothing more |
| Gemini, Bedrock, Azure, Vertex | the model gateway: [models.yaml](../../deploy/compose/models.yaml) in Compose, `modelGateway` in Helm |
| any key | `KUMONREN_MCP_SECRET`, which seals it. Compose has it; in Helm put it into the Secret |

After an upgrade restart the model gateway, because it reads its files only at the start.

## How a provider is asked

| Provider | Format |
|---|---|
| Anthropic | its Messages API |
| OpenAI with the address `api.openai.com` | its Responses API |
| everything else | chat completions, through the model gateway where the installation has one |

The hub sends requests to Anthropic and to `api.openai.com` itself, also in an installation with the model gateway, so its network has to let them out. Both return the reasoning of the model in a form that only they can read. The hub gives it back with the next request, so that the model goes on with its thought after a tool. Another model, key or address never gets it, and it is left out behind a place where the conversation was changed or summarised.

For the model of the [configuration](operator.md#models) the address decides in the same way. `KUMONREN_MODEL_FORMAT` overrides it: `anthropic`, `responses` or `chat`. A gateway with the Messages API of Anthropic needs `anthropic`.

## Sign in with a cloud account

No key is stored. LiteLLM signs in with the identity that it runs with, so give that identity the right to call the models.

**Kubernetes.** Make a ServiceAccount in the namespace of the release, connect it to the cloud account and name it:

```yaml
modelGateway:
  enabled: true
  serviceAccount: kumonren-models
  # Azure only
  podLabels:
    azure.workload.identity/use: "true"
```

| Cloud | The ServiceAccount | The right |
|---|---|---|
| AWS | annotation `eks.amazonaws.com/role-arn`, or an association of EKS Pod Identity | `bedrock:InvokeModel` and `bedrock:InvokeModelWithResponseStream` |
| Azure | annotation `azure.workload.identity/client-id` | the role Cognitive Services OpenAI User on the resource |
| Google | annotation `iam.gke.io/gcp-service-account`, or a grant to the ServiceAccount itself | the role Vertex AI User on the project |

**One computer in a cloud.** The machine's own role or identity is used. On AWS a container needs a hop limit of 2 for the metadata service.

**Keys in the gateway win over a role.** With `AWS_BEARER_TOKEN_BEDROCK`, or `AWS_ACCESS_KEY_ID` with `AWS_SECRET_ACCESS_KEY`, in the environment of the model gateway, LiteLLM uses that key for a provider that was added with a role, also to take on a role of another account. With `AZURE_API_KEY`, `AZURE_OPENAI_API_KEY`, `AZURE_AI_API_KEY` or `AZURE_AD_TOKEN` there, the gateway refuses an Azure provider that was added with a role. Do not set them there if roles should sign in.

**A role in another AWS account.** Enter its ARN in the form. Its trust policy has to allow the identity of the gateway to call `sts:AssumeRole`.

## What to enter

- **Model** is the name that the provider uses: for Bedrock the model or inference profile ID, for Azure the name of the deployment.
- **Prices** are what your contract says. Spend and limits are counted with them.
- **A gateway of your own** must not repeat requests itself (in LiteLLM, `num_retries: 0`). The hub returns the money of a refused request, and a refused repeat would hide an earlier attempt that was billed.
- **Tokens of an image**: without it the model gets no images.
- **Test** asks the model to use a tool: an agent cannot work with a model that only talks.
- **Prompt cache**: on for Anthropic, and OpenAI keeps one by itself. Enter both cache prices. Without them cached input counts as new input, and what is written into the cache as a quarter more than that, so that spend is never counted too low. For Claude models behind the gateway mark the cache too.
- **Reasoning effort**: `low`, `medium` or `high`; some models also take `none`, `minimal`, `xhigh` or `max`. An empty field leaves it to the model. Claude models up to 4.5 know no such word: for them it is ignored, and they do not think.

## When the provider is away

If it cannot be reached or answers that it is busy, the task sleeps and asks again: after 30 seconds, then less often, for some hours.

## When it does not work

| The page says | Do |
|---|---|
| The provider refused the key | check the key, or the rights of the role |
| Only the model gateway can reach this provider | turn on the model gateway |
| The hub has no secret that opens the key | restore the `KUMONREN_MCP_SECRET` of that time, or enter the key again ([how to change it](secrets.md#change-the-sealing-secret)) |
| the answer names another model | enter the exact name, with its date. Anthropic, OpenAI and the model gateway spare you the date |
| the model answered but did not use the tool it was given | choose a model that can use tools, or turn tools on in its server |

## Who can reach the gateway

Where the model gateway runs, whoever holds its key can name a provider and an address of their own, and the gateway then signs in with its own identity or keys and sends them there. Treat that key like the keys of the providers.

## Logs

The log of LiteLLM has the words of the provider. To change `KUMONREN_MCP_SECRET` without losing these keys, follow [the four steps](secrets.md#change-the-sealing-secret).