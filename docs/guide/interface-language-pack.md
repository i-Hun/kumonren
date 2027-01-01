# Interface language pack

The hub ships English and Russian. You can offer one more interface language by
installing a reviewed `language-pack.json` in `$KUMONREN_UI_DIR` (`/ui` in the
hub image). This is optional. No image rebuild or server language setting is
needed. See the [partial French example](examples/language-pack.fr.json).

Before installing, have someone fluent in the language check each translation
against the [English catalog](../../kumonren-ui/i18n/locales/en/), especially
sign-in, errors and prompts that ask a person to act. Test the result in a
browser before making it available to others. Install only the file you
reviewed; the hub does not download packs, and no field in the file certifies
that someone reviewed it.

- Use JSON with `version: 1`, a canonical locale tag such as `fr` or `fr-CA`,
  the language's own display `name`, and a `messages` object of dotted English
  message keys and text values. Do not use English or Russian tags, including
  regional variants. Keep the file under 256 KiB.
- Keep the English placeholders (such as `{n}`) in every plural form, separated
  by `|`. Do not add HTML or references to other messages. Omit untranslated
  keys; they appear in English. One invalid entry rejects the whole file.
- Mount **only the file**, read-only, not the `/ui` directory. For Compose, add
  this volume to `services.hub.volumes` in your local overlay and recreate the
  hub service with your existing overlays. On Kubernetes, mount the file from a
  ConfigMap as a read-only `subPath` at `/ui/language-pack.json` and roll out the
  hub Pods. On a host without a container, place the file in the configured UI
  directory. Make sure the file is readable by the hub process (UID 10001 in
  the image).

```yaml
- /absolute/path/to/reviewed/language-pack.json:/ui/language-pack.json:ro
```

Reload `/app/` and check the new option in **Interface language**. It is not
selected automatically. Choosing it applies only in this browser and only for
the current account (or separately for the signed-out visitor). It does not
change the account's English or Russian setting, or the language of model
output. Choosing English or Russian returns to the usual behavior.

To roll back, restore the previous reviewed file or remove the mount and
recreate the hub container or Pods. For an unmounted host file, restore or
remove it directly. Reload the page. If the file is missing or invalid, only the
built-in languages are offered and the browser discards the supplemental choice.
If the hub cannot send the file promptly, that page load offers only the
built-in languages, and the choice returns with the next load that reads it.
