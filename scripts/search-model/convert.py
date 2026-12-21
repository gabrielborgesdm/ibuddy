"""Converts EmbeddingGemma 2's text encoder to Core ML for IBuddy (ADR 0023).

Run through `scripts/build-search-model.sh`, which pins the Python packages. Writes, into the output folder:
  EmbeddingGemma2.mlpackage   fp16 compute, 8-bit weights, one model with sequence lengths 128, 256 and 512
                              (or one model per length with --split, when enumerated shapes can't be converted)
  vocab.tsv, merges.tsv       the tokenizer, keyed on hex-encoded UTF-8 bytes (Foundation JSON collapses keys)
  prompts.json                the model card's query and document prompts
  probe.json                  a fixed text and its reference vector from PyTorch fp32, for the app's self-check
  tokenizer-fixture.json      Hugging Face token ids for the fixture texts, for the parity test
  manifest.json               file names, sizes, SHA-256 of every file and of the whole folder

Model: google/embeddinggemma-2 (Apache-2.0). Weights are downloaded from Hugging Face; telemetry is off.
"""

import argparse
import hashlib
import json
import os
import sys
import time

os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")

import numpy as np
import torch
import coremltools as ct
import coremltools.optimize.coreml as cto
from sentence_transformers import SentenceTransformer

MODEL_ID = "google/embeddinggemma-2"
LENGTHS = [128, 256, 512]
PROBE_TEXT = "task: search result | query: when does the return flight leave"
FALLBACK_PROMPTS = {"query": "task: search result | query: ", "document": "title: none | text: "}


class Encoder(torch.nn.Module):
    """The text tower with masked mean pooling and L2 normalization inside, as one Core ML model."""

    def __init__(self, auto_model):
        super().__init__()
        self.auto_model = auto_model

    def forward(self, input_ids, attention_mask):
        additive = (1.0 - attention_mask[:, None, None, :].to(torch.float32)) * -1e9
        # The sliding window (1024) is longer than every length we convert, so both masks are the same.
        masks = {"full_attention": additive, "sliding_attention": additive}
        hidden = self.auto_model(input_ids=input_ids, attention_mask=masks).last_hidden_state
        keep = attention_mask.unsqueeze(-1).to(hidden.dtype)
        pooled = (hidden * keep).sum(1) / keep.sum(1).clamp(min=1)
        return torch.nn.functional.normalize(pooled, dim=-1)


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def tree_hash(root):
    """SHA-256 over every file under `root`, sorted by relative path: path, NUL, the file's SHA-256, newline.

    The app computes the same value (SearchModelAssets) and rejects a mismatch."""
    entries = []
    for folder, _, names in os.walk(root):
        for name in names:
            path = os.path.join(folder, name)
            relative = os.path.relpath(path, root)
            if relative in ("manifest.json",) or relative.startswith("."):
                continue
            entries.append((relative, sha256_file(path)))
    digest = hashlib.sha256()
    for relative, file_hash in sorted(entries):
        digest.update(f"{relative}\0{file_hash}\n".encode())
    return digest.hexdigest(), dict(sorted(entries))


def hex_bytes(text):
    return text.encode("utf-8").hex()


def write_tokenizer(model, out):
    tokenizer_json = json.loads(model.tokenizer.backend_tokenizer.to_str())
    vocab = tokenizer_json["model"]["vocab"]
    merges = tokenizer_json["model"]["merges"]
    with open(os.path.join(out, "vocab.tsv"), "w", encoding="utf-8") as handle:
        for token, token_id in sorted(vocab.items(), key=lambda item: item[1]):
            handle.write(f"{token_id}\t{hex_bytes(token)}\n")
    with open(os.path.join(out, "merges.tsv"), "w", encoding="utf-8") as handle:
        for merge in merges:
            left, right = merge.split(" ", 1) if isinstance(merge, str) else merge
            handle.write(f"{hex_bytes(left)}\t{hex_bytes(right)}\n")
    return {
        "bos": model.tokenizer.bos_token_id,
        "eos": model.tokenizer.eos_token_id,
        "pad": model.tokenizer.pad_token_id,
    }


def export(encoder, length, dynamic):
    ids = torch.ones((1, length), dtype=torch.int64)
    mask = torch.ones((1, length), dtype=torch.int64)
    kwargs = {}
    if dynamic:
        seq = torch.export.Dim("seq", min=LENGTHS[0], max=LENGTHS[-1])
        kwargs["dynamic_shapes"] = {"input_ids": {1: seq}, "attention_mask": {1: seq}}
    with torch.no_grad():
        program = torch.export.export(encoder, (ids, mask), strict=False, **kwargs)
    program = program.run_decompositions({})
    for node in program.graph.nodes:
        if node.op == "call_function" and str(node.target).startswith("aten.__or__"):
            node.target = torch.ops.aten.logical_or.default
        elif node.op == "call_function" and str(node.target).startswith("aten.__and__"):
            node.target = torch.ops.aten.logical_and.default
    program.graph_module.recompile()
    return program


def convert(program, shape):
    return ct.convert(
        program,
        inputs=[
            ct.TensorType(name="input_ids", shape=shape, dtype=np.int32),
            ct.TensorType(name="attention_mask", shape=shape, dtype=np.int32),
        ],
        outputs=[ct.TensorType(name="embedding")],
        minimum_deployment_target=ct.target.iOS18,
        compute_precision=ct.precision.FLOAT16,
        convert_to="mlprogram",
    )


def quantize(model):
    config = cto.OptimizationConfig(
        global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel")
    )
    return cto.linear_quantize_weights(model, config)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--fixture-texts", help="JSON list of texts for tokenizer-fixture.json")
    parser.add_argument("--split", action="store_true", help="one model per length instead of enumerated shapes")
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)

    started = time.time()
    model = SentenceTransformer(
        MODEL_ID, device="cpu", model_kwargs={"torch_dtype": torch.float32},
        config_kwargs={"vision_config": None, "audio_config": None},
    )
    auto_model = model[0].auto_model.eval()
    auto_model.config._attn_implementation = "eager"
    try:
        auto_model.config.text_config._attn_implementation = "eager"
    except Exception:
        pass
    encoder = Encoder(auto_model).eval()

    special = write_tokenizer(model, args.out)
    prompts = dict(FALLBACK_PROMPTS)
    for key in prompts:
        if getattr(model, "prompts", None) and model.prompts.get(key):
            prompts[key] = model.prompts[key]
    with open(os.path.join(args.out, "prompts.json"), "w") as handle:
        json.dump(prompts, handle, indent=1)

    # Reference vector for the app's self-check, from PyTorch fp32 with the Hugging Face tokenizer.
    probe_vector = model.encode([PROBE_TEXT], normalize_embeddings=True)[0].tolist()
    with open(os.path.join(args.out, "probe.json"), "w") as handle:
        json.dump({"text": PROBE_TEXT, "vector": probe_vector}, handle)

    if args.fixture_texts:
        texts = json.load(open(args.fixture_texts))
        ids = [model.tokenizer(text, truncation=True, max_length=512)["input_ids"] for text in texts]
        with open(os.path.join(args.out, "tokenizer-fixture.json"), "w") as handle:
            json.dump([{"text": text, "ids": item} for text, item in zip(texts, ids)], handle, ensure_ascii=False)

    packages = []
    if not args.split:
        try:
            program = export(encoder, 256, dynamic=True)
            shapes = ct.EnumeratedShapes(shapes=[(1, n) for n in LENGTHS], default=(1, 256))
            converted = quantize(convert(program, shapes))
            name = "EmbeddingGemma2.mlpackage"
            converted.save(os.path.join(args.out, name))
            packages.append({"file": name, "lengths": LENGTHS})
            print("enumerated-shape model saved", round(time.time() - started), "s")
        except Exception as error:  # noqa: BLE001
            print("ENUMERATED SHAPES FAILED, falling back to one model per length:", type(error).__name__, str(error)[:600])
            args.split = True
    if args.split:
        for length in LENGTHS:
            program = export(encoder, length, dynamic=False)
            converted = quantize(convert(program, (1, length)))
            name = f"EmbeddingGemma2-{length}.mlpackage"
            converted.save(os.path.join(args.out, name))
            packages.append({"file": name, "lengths": [length]})
            print("saved", name, round(time.time() - started), "s")

    total, files = tree_hash(args.out)
    size = sum(os.path.getsize(os.path.join(f, n)) for f, _, ns in os.walk(args.out) for n in ns)
    manifest = {
        "model": MODEL_ID,
        "license": "Apache-2.0",
        "dimensions": len(probe_vector),
        "packages": packages,
        "special": special,
        "bytes": size,
        "sha256": total,
        "files": files,
    }
    with open(os.path.join(args.out, "manifest.json"), "w") as handle:
        json.dump(manifest, handle, indent=1)
    print("done", round(time.time() - started), "s;", round(size / 1e6), "MB; sha256", total)


if __name__ == "__main__":
    sys.exit(main())
