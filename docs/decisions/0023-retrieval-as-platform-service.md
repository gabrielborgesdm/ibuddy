# 0023: Retrieval is a platform service, with an on-device search model downloaded on first use

- Status: Accepted
- Date: 2026-12-21
- Change: `add-obsidian-knowledge`
- Supersedes: [0009](0009-knowledge-as-plugin.md)

## Context
The user keeps notes, PDFs and screenshots in an Obsidian vault, in several languages, and wants to ask about them by meaning ("when am I traveling back?"). [ADR 0009](0009-knowledge-as-plugin.md) made retrieval a Knowledge *plugin* built on `NLContextualEmbedding`, `sqlite-vec` and FTS5. Two things changed. First, a plugin can be turned off and any other plugin can resolve its service, which breaks both availability (chat attachments, projects, memory and mail need retrieval too) and ownership (no plugin should read another plugin's sources). Second, a spike on a real vault (2026-12-20, 66 frozen queries in several languages, numbers only below) measured the options.

## Spike numbers
Retrieval quality, recall@5 and MRR@10 on 66 queries (53 had little or no word overlap with their answer):

| Setup | R@5 | MRR@10 |
|---|---|---|
| keyword search (FTS5 word + trigram, df cut-off) | 0.61 | 0.47 |
| vector, `NLContextualEmbedding` (mean-pooled) | 0.24 | 0.16 |
| vector, multilingual-e5-small | 0.74 | 0.55 |
| vector, EmbeddingGemma 2, 256 dimensions | 0.86 | 0.73 |
| **vector, EmbeddingGemma 2, 768 dimensions** | **0.88** | **0.73** |
| hybrid EmbeddingGemma 2, keywords at weight 0.25 | 0.86 | 0.68 |
| hybrid EmbeddingGemma 2, keywords at weight 1.0 | 0.74 | 0.57 |

- Note-level recall@5 was 0.98 for the vector setup. On 12 exact-identifier queries keyword search scored 1.00, vector 0.92 and the hybrid with keywords at weight 1.0 1.00, so keywords stay at a low weight.
- The context header (title, heading path, properties) adds 3 to 5 points. A cap of one hit per document gave the best recall. Title, alias, link and recency boosts hurt MRR at every scale. A reranker gained 1 to 5 points for about 2 s, inside the noise of 66 queries.
- Core ML, text tower, batch 1: fp16 compute with 8-bit weights is 273 MB, 15 ms on all compute units (12 ms on the Neural Engine), cosine 0.9997 against PyTorch fp32. **fp16 on the CPU alone degrades silently** (cosine 0.976). Cold compile took 11 to 63 s on the Mac and up to 9 GB of memory for an fp32 compile; later loads took 1.2 to 1.5 s. No iPhone number exists yet.
- Brute-force cosine with Accelerate over 50,000 vectors of 768 dimensions takes about 6 ms (154 MB), so no vector index is needed.
- The in-house byte-level BPE tokenizer matched the Hugging Face reference on 1,096 of 1,096 texts once the vocabulary was keyed on bytes (Foundation string keys merged 431 of 1,086 entries that differ only by invisible characters).
- The on-device model does not see an image a tool returns (0 of 8 runs) but sees one attached to a follow-up request in the same session (2 of 2).

## Decision
- **Retrieval is a platform service, not a plugin.** The value types and the `KnowledgeSource`, `KnowledgeIndex` and `Embedder` protocols live in `IBuddyPluginSDK`; the engine (chunking, SQLite index, search, embedder, model delivery, indexing) lives in `IBuddyServices` and knows nothing about Obsidian. A plugin reaches it only through `context.knowledge`, a handle bound to its own plugin id that registers, indexes and searches only that plugin's sources. `KnowledgeService` is no longer a `PluginService`.
- **A plugin's results are as strict as the sources it owns.** The agent combines the policy of every source a plugin owns into each of its tool results, so `read_note`, which reads files directly, is covered as well as search.
- **The search model is EmbeddingGemma 2's text encoder** (Apache 2.0, 100+ languages), converted to Core ML with 8-bit weights (273 MB), compute units `.all`, with a self-check against a stored probe vector (cosine ≥ 0.999) after every load and a fall back to `.cpuAndGPU`, then to words only.
  - **Licence.** Apache 2.0. The notice ships in the app's acknowledgements. To remove the model: delete `Config/SearchModel/` and the Background Assets pack, remove the notice and the `GemmaEmbedder`; search keeps working by words only.
  - **Delivery.** Background Assets (an Apple-hosted asset pack) for Release, after the user agrees, asking before cellular, with progress, cancel and resume, and a SHA-256 check. Debug builds bundle the model from `scripts/build-search-model.sh`, so it can be tried before any TestFlight build. The weights are never committed.
- **Search is vector first** with a keyword group (FTS5 `unicode61 remove_diacritics 2` and `trigram`, a document-frequency cut-off at 15%) at weight 0.25, fused by reciprocal rank fusion (k = 60), capped at one hit per document for notes and two for passages. No reranker and no per-language code. Without the model, search matches words only and says why.
- **Storage** is SQLite through the system `SQLite3` API in the App Group, protected until the first unlock, deleted when the source is disconnected. Vectors are `Float32` BLOBs searched by brute force in memory.

## Why not the alternatives
- **`NLContextualEmbedding`**: recall@5 of 0.24 on the spike set against 0.88 for EmbeddingGemma 2. The architecture docs named it as the default; this replaces that.
- **`sqlite-vec`**: not needed up to 50,000 chunks (about 6 ms), and a third-party native extension is more attack surface and a dependency under [ADR 0006](0006-dependency-policy.md). That approval is withdrawn.
- **A Knowledge plugin** ([0009](0009-knowledge-as-plugin.md)): can be disabled and read by any plugin.
- **A bigger or multimodal model**: image embeddings looked promising on 11 queries but need a second 170M-parameter model; images are found through their text and context for now.

## Consequences
- A 273 MB download on first use, and one more third-party artifact (the weights), recorded here.
- The first Core ML compile on an iPhone is unmeasured; it runs once after the download, in the background, while search works by words.
- `PluginSDK` moves to 0.7.0: `KnowledgeService` is removed, `PluginContext` gains `knowledge` and `files`, `ToolOutput` gains images.
- The Release download path can't be tried before the first TestFlight build; it is covered by a fake asset source and a manual check.
