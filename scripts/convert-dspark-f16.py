#!/usr/bin/env python3
"""Rewrite a DSpark GGUF with BF16 tensors (e.g. markov_w1 heads) dequantized to F16.

Every other tensor and all GGUF metadata are copied unchanged.
Usage:
    python3 scripts/convert-dspark-f16.py \
        ~/models/dspark-Inkling-2-Mini-Q8_0_Old.gguf \
        ~/models/dspark-Inkling-2-Mini-Q8_0-F16-head.gguf
"""
import sys
import numpy as np
import gguf
from gguf import GGUFReader, GGUFWriter, GGMLQuantizationType as Q
from gguf.quants import dequantize


def main() -> int:
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <input.gguf> <output.gguf>", file=sys.stderr)
        return 2

    src, dst = sys.argv[1], sys.argv[2]
    r = GGUFReader(src)
    arch_field = r.fields["general.architecture"]
    arch = bytes(arch_field.parts[arch_field.data[0]]).decode()
    w = GGUFWriter(dst, arch)

    for name, f in r.fields.items():
        if name.startswith("GGUF.") or name == "general.architecture":
            continue
        vt = f.types[0]
        if vt == gguf.GGUFValueType.ARRAY:
            sub = f.types[-1]
            vals = [
                bytes(f.parts[i]).decode("utf-8", "replace")
                if sub == gguf.GGUFValueType.STRING
                else f.parts[i].tolist()[0]
                for i in f.data
            ]
            w.add_key_value(name, vals, vt, sub_type=sub)
        elif vt == gguf.GGUFValueType.STRING:
            w.add_key_value(name, bytes(f.parts[f.data[0]]).decode("utf-8", "replace"), vt)
        else:
            w.add_key_value(name, f.parts[f.data[0]].tolist()[0], vt)

    for t in r.tensors:
        shape = list(reversed([int(x) for x in t.shape]))  # numpy order
        if t.tensor_type == Q.BF16:
            a32 = dequantize(t.data, t.tensor_type).reshape(shape)
            assert np.isfinite(a32).all() and np.abs(a32).max() < 65504, t.name
            arr = a32.astype(np.float16)
            w.add_tensor(t.name, arr, raw_dtype=Q.F16)
            print("F16:", t.name, t.tensor_type.name, shape)
        else:
            w.add_tensor(
                t.name,
                t.data,
                raw_shape=shape if t.tensor_type in (Q.F32, Q.F16, Q.BF16) else None,
                raw_dtype=t.tensor_type,
            )

    w.write_header_to_file()
    w.write_kv_data_to_file()
    w.write_tensors_to_file()
    w.close()
    print("wrote", dst)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
