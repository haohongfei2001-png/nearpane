from pathlib import Path
import json, sys
from compare import cleanup_gate, singleton_samples
root = Path(sys.argv[1])
results = {}
for lane in ["fast", "full"]:
    directory = root / ("cdf4379c-" + lane) / "independent-runtime/runtime"
    runtime = json.loads((directory / "summary.json").read_text())
    gate = cleanup_gate(runtime, directory)
    measurement = singleton_samples(runtime["productReceipt"], 3)
    results[lane] = {"runtimeDirectory": str(directory), "cleanupGate": gate,
                     "originalProductStatus": runtime["productReceipt"]["status"],
                     "singletonSamples": len(measurement["samples"]),
                     "missingOrInvalidSteps": measurement["missingOrInvalidSteps"]}
print(json.dumps(results, indent=2, sort_keys=True))
assert all(value["cleanupGate"]["confirmed"] for value in results.values())
assert results["fast"]["singletonSamples"] == 6
assert results["full"]["singletonSamples"] == 2
