"""Drive the same newline-delimited JSON protocol against any native client."""
import json,subprocess,sys
from pathlib import Path
root=Path(__file__).resolve().parents[1]
program=sys.argv[1:] or [str(root/".build/reflex")]
if not sys.argv[1:]:
    subprocess.run(["xcrun","swiftc","-module-cache-path",str(root/".build/reflex-cache"),str(root/"Team/Core/Geometry.swift"),str(root/"Team/Core/Reflex.swift"),str(root/"Team/Core/LocalFile.swift"),str(root/"Tools/ReflexCLI.swift"),"-o",program[0]],check=True)
cases=json.loads((root/"Contracts/screens.json").read_text())
lines=subprocess.run(program,input="".join(json.dumps(a)+"\n" for a,_ in cases),text=True,capture_output=True,check=True).stdout.splitlines()
assert len(lines)==len(cases)
for line,(action,want) in zip(lines,cases):
    snap=json.loads(line)
    for key,value in want.items():
        assert snap["state"].get(key,snap.get(key))==value,(action,key,snap)
print("PASS",len(cases),"shared Reflex steps")
