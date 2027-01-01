"""Extract the FP16 tensor constants in ArrayPress's Stem Fission Core AI graph."""
import json
import sys
from pathlib import Path

import numpy as np
from coreai.authoring.asset import AIModelAsset
from coreai._compiler import ir
from coreai._compiler._mlir_libs._coreaiIR._bindings import compiler


def export(source, target):
    program = AIModelAsset.load(source).program
    module = program._module._mlir_module
    graph = next(op for op in module.body.operations if str(op.attributes["sym_name"]) == '"main"')
    block = graph.regions[0].blocks[0]
    target.mkdir(parents=True, exist_ok=True)
    manifest = {}
    with module.context, ir.Location.unknown():
        attrs = list(graph.attributes["arg_attrs"])
        data = (source / "main.mlirb").read_bytes()
        pos = 0
        for op in list(block.operations):
            if op.operation.name != "coreai.constant" or "xf16" not in str(op.result.type):
                continue
            name = f"w{len(manifest)}"
            shape = op.result.type.shape
            raw = np.empty(int(np.prod(shape)) * 2, dtype=np.uint8)
            compiler.copy_constant_value_to_array(constant_op=op.operation, destination=raw)
            # Constants usually follow graph order. Search the full file for
            # reordered or shared constants before accepting an offset.
            payload = raw.tobytes()
            offset = data.find(payload, pos, pos + len(payload) + 1_000_000)
            if offset < 0:
                offset = data.find(payload)
            if offset < 0:
                raise ValueError(f"Missing bytes for {name} in {source}")
            pos = max(pos, offset + len(payload))
            manifest[name] = {"offset": offset, "shape": shape}
            arg = block.add_argument(op.result.type, ir.Location.unknown())
            attrs.append(ir.DictAttr.get({"coreai.name": ir.StringAttr.get(name)}))
            op.result.replace_all_uses_with(arg)
            op.operation.erase()

        graph.attributes["arg_attrs"] = ir.ArrayAttr.get(attrs)
        results = ir.FunctionType(graph.attributes["function_type"].value).results
        signature = ir.FunctionType.get([x.type for x in block.arguments], list(results))
        graph.attributes["function_type"] = ir.TypeAttr.get(signature)
        module.operation.verify()
        (target / (source.name + ".json")).write_text(json.dumps(manifest, separators=(",", ":")))
        program.save_asset(target / source.name)
        print(f"Externalized {len(manifest)} FP16 tensors")


if __name__ == "__main__":
    export(Path(sys.argv[1]), Path(sys.argv[2]))
