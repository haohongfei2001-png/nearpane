import copy
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import r4_hosted_ordinary as ordinary
import r4_public_upgrade_cloud as cloud


class HostedOrdinaryTests(unittest.TestCase):
    def test_processes_include_transitive_children_and_detached_profile_executable(self):
        uid=os.getuid()
        other=uid+1
        profile=Path("/test/profile")
        paths={30:ordinary.HOST_EXE,31:Path("/test/child"),32:Path("/test/grandchild"),
               33:profile/"modules/real-helper",34:Path("/test/profile-copy/unrelated")}
        table=(f"1 0 {other} /sbin/launchd\n30 1 {uid} NearpaneHost\n31 30 {uid} child\n"
               f"32 31 {uid} grandchild\n33 1 {uid} real-helper\n34 1 {uid} unrelated\n35 1 {uid} gone")
        def resolve(pid):
            if pid not in paths: raise ValueError("exited")
            return paths[pid]
        records,unknown=ordinary.related_processes(table,30,profile,resolve)
        self.assertEqual([(i["pid"],i["root"]) for i in records],[(30,"application"),(31,"descendant"),
                                                                  (32,"descendant"),(33,"profile")])
        self.assertEqual(unknown,1)
        with self.assertRaises(ValueError): ordinary.related_processes(table,34,profile,resolve)
        with self.assertRaises(ValueError): ordinary.related_processes(table+"\n30 1 0 duplicate",30,profile,resolve)

    def samples(self):
        return [dict(pid=300,kernelStart=801,start=100+3*i,end=101+3*i,residentBytes=4096+i,footprintBytes=2048,
                     cpuUserTicks=5*i,cpuSystemTicks=3*i,secondsPerTick=.0001,unclassifiedSameUID=0,
                     related=[dict(pid=300,parentPID=1,root="application",executable="Contents/MacOS/NearpaneHost")])
                for i in range(6)]

    def test_bounded_resources_report_what_was_observed(self):
        rows=self.samples()
        result=ordinary.review_resources(rows,300)
        self.assertTrue(result["onlyOriginalHostObserved"])
        self.assertAlmostEqual(result["cpuSeconds"],.004)
        rows[4]["related"].append(dict(pid=301,parentPID=300,root="descendant",executable="service"))
        self.assertFalse(ordinary.review_resources(rows,300)["onlyOriginalHostObserved"])
        for key,value in (("pid",310),("kernelStart",806),("end",10),("secondsPerTick",.0002),("cpuUserTicks",0)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                bad=copy.deepcopy(rows); bad[4][key]=value
                ordinary.review_resources(bad,300)

    def test_upgrade_and_supplement_must_share_original_second_process_and_normal_exit(self):
        rows=self.samples(); live=dict(pid=300,birthSeconds=10,birthMicros=5,liveCDHash="original")
        stopped=dict(live,normalRequestAccepted=True,kernelWaitStatus=0)
        facts={"resources":{"observed":True,"facts":ordinary.review_resources(rows,300)},
               "management":{"observed":True,"facts":{"window":22,"index":"management/management-index.json"}}}
        installed=dict(run="actual",candidate={"source":"exact"},cycles=[None,dict(live=live,exit=stopped)])
        raw=dict(run=installed["run"],candidate=installed["candidate"],target=live,measurements=facts)
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp).resolve()
            with patch.object(cloud,"OUTPUT",root):
                sub=root/"ordinary";sub.mkdir()
                (sub/"management").mkdir()
                (sub/"management/closing-seal.json").write_text(json.dumps(dict(hostPID=300,hostBirth=10000005,hostCDHash="original",window=22)))
                (sub/"observations.json").write_text(json.dumps(raw))
                (sub/"resources.jsonl").write_text("\n".join(map(json.dumps,rows)))
                cloud.archive_ordinary(root)
                self.assertEqual(cloud.verify_ordinary(root,installed)["target"],live)
                with self.assertRaises(ValueError):
                    cloud.verify_ordinary(root,dict(installed,run="different"))
                stopped["birthMicros"]+=1
                with self.assertRaises(ValueError): cloud.verify_ordinary(root,installed)
                stopped["birthMicros"]-=1
                rows[0]["residentBytes"]=1024
                (sub/"resources.jsonl").write_text("\n".join(map(json.dumps,rows)))
                with self.assertRaises(ValueError): cloud.verify_ordinary(root,installed)


if __name__ == "__main__":
    unittest.main()
