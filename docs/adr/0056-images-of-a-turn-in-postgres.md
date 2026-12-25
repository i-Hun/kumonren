# ADR-0056: Images of a turn are kept in PostgreSQL and named by digest

Status: accepted 2026-12-24. Amends [ADR-0014](0014-kumonren-engine.md). [ADR-0074](0074-images-leave-with-their-turn.md) moves the bytes to S3 and deletes images of finished turns.

## Context
The personal agent makes charts and screenshots but could not look at them: a model request held text only, because its price is bounded by bytes. An image is large, and its bytes say nothing about its tokens. A turn may move to another engine, which has to repeat a request exactly, while the file in the sandbox may have changed.

## Decision
1. **One setting.** `KUMONREN_MODEL_IMAGE_TOKENS` is the most tokens that the model takes for one image. Without it, or with 0, the model sees no images and gets no tool. It may be at most a quarter of the input.
2. **The bytes are frozen once.** `view_image` reads the file in parts and compares its digest. The hub checks size and signature and keeps the bytes in `images.image` under the turn and the SHA-256. The table is append-only. The hub does not decode pixels.
3. **Limits.** PNG, JPEG, WebP and GIF, 2 MB for one image, 10 different ones for a turn.
4. **The history holds a name.** It is a field of the tool result, never a mark in its text: any file could contain such a mark. The engine, the journal and the input of a model request carry only the name, so the digest of the input stays the same after a crash.
5. **The provider gets the bytes last.** The adapter puts them as a `data:` address into a user message behind all results of the reply, because most servers take no image in a tool message. A name that this turn does not have is refused before money is reserved.
6. **Money and context.** The maximum price is the bytes of the text and the tokens of every image. The planner of the working copy counts the same tokens.
7. **An image leaves with its result.** Removing, retelling or summarising the result drops it. An image shown twice is sent once, with the later result. The request for a summary carries no images: the model retells what it wrote about them.

## Alternatives
- **Object storage.** It fits large files, but the limits keep a turn under 20 MB, and every installation would run one more service.
- **Bytes in the history.** One table less. Every read of the journal would carry them, and an event holds at most 1 MB.
- **Read the file again for each request.** Nothing to store, but the file may change or disappear, and a repeated request would differ.
- **Count tokens from the size in pixels.** Closer to the real price, but each model has its own formula, and the hub would have to parse four formats.

## Consequences
- The database and its backups grow with images. Nothing deletes them yet, as nothing deletes the history.
- A wrong setting makes the bound wrong: it has to be the maximum in the documentation of the model.
- A file with the right signature and broken content is refused only by the provider, and that ends the turn.
- A provider may limit the size of a request below 10 images of 2 MB. The model can remove results.
- Results of one reply cannot be summarised apart: with a bound near a quarter of the input, four images in one reply end the turn.
- The setting is to be changed when no turn runs. An unfinished model request that is repeated under another setting may be refused as a different one, and that ends the turn.
- Images that people send, and images in the web page, are not part of this.
