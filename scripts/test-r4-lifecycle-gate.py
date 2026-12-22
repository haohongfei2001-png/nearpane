#!/usr/bin/env python3
"""Synthetic release-tool controls. No application, desktop or credentials are used."""
import copy
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import uuid

from r4_lifecycle_gate import verify_lifecycle


class LifecycleGateTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.root = Path(self.folder.name)
        self.nonce = str(uuid.uuid4())
        self.topology = [dict(display=str(uuid.uuid4()), spaces=[dict(id=11,kind=0,current=1,uuid=str(uuid.uuid4()))])]
        self.paths = dict(walLeasesGuardian="full.json", originalHostExited="crash.json",
                          originalWorkerReturned="return.json", sameLedgerRestart="restart.json",
                          arrivalBeforeNextClick="life.json", newWindowClosed="life.json", fixtureExited="life.json",
                          createdSpaceCleanup="last.json")
        profile = "/enrolled/profile"
        self.raw_paths = set()
        def save(name, value, newline=False):
            data = json.dumps(value).encode() + (b"\n" if newline else b"")
            (self.root / name).write_bytes(data)
            self.raw_paths.add(name)
            return hashlib.sha256(data).hexdigest()
        def worker(host):
            worker_nonce, generation = str(uuid.uuid4()), str(uuid.uuid4())
            diagnostic = f"spaces-worker-{worker_nonce}.jsonl"
            lifecycle = f"spaces-lifecycle-{generation}.json"
            owner = dict(backend="spaces", generation=generation, environment=dict(engineRevision="e"*40, hostCDHash="f"*40))
            raw = dict(schema=2, nonce=worker_nonce, bootID=self.nonce, owner=owner, installedWorkerSHA256="1"*64,
                       host=dict(pid=host,birth=host+50,executable="/Applications/Nearpane.app/Contents/MacOS/NearpaneHost"),
                       worker=dict(pid=host+3,birth=host+70,executable=profile+"/Nearpane/Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine"),
                       diagnostic=diagnostic)
            term = dict(event="spacesWorker", phase="closed", lifecycleNonce=worker_nonce, pid=host+3, birth=host+70,
                        parentPID=host, parentBirth=host+50, transport=0,status=0,owned=0,flags=0,engineDestroyed=True,pendingDrained=True)
            if host == 200:
                leases = []
                for n,p in ((61,30),(62,40)):
                    original = dict(window=dict(number=n,pid=p,birth=p+50),lifetime=str(uuid.uuid4()))
                    leases.append(dict(owner=owner, original=original, hidden=dict(original, visibility="stageSpace",hiddenSpaceID=n-49)))
                self.ledger = save("ledger-before-crash.json", dict(owner=owner, owned=leases))
            return dict(pid=host+3, birth=host+70, bootID=self.nonce, hostPID=host, hostBirth=host+50, nonce=worker_nonce,
                        path=lifecycle, sha256=save(lifecycle,raw), diagnostic=diagnostic, diagnosticSHA256=save(diagnostic,term,True),
                        hostExecutable=raw["host"]["executable"],workerExecutable=raw["worker"]["executable"],
                        sourceRevision="e"*40,hostCDHash="f"*40,measuredWorkerSHA256="1"*64)
        def reads(worker, mode, departed=False):
            home = mode == "home"
            windows = []
            for i, pid in enumerate((30, 30, 40)):
                number = 60+i
                space = 11 if home or not i else 11+i
                w = dict(pid=pid, birth=pid+50, number=number, verified=True)
                if departed and i == 2:
                    w.update(ownerGenerationExited=True, completeCGWindowAbsence=True, procReadBytes=0, procReadErrno=3, observedBirth=0)
                else:
                    w.update(expectedFrame=[100,100,200,300], observedFrame=[100,100,200,300], identityMatches=True,
                             foreignProcess=True, geometryPreserved=True, windowSpaceCount=1, spaceContainsWindow=True,
                             expectedSpace=space, windowSpace=space, expectedOnScreen=space == 11, onScreen=int(space==11))
                windows.append(w)
            observed = dict(pid=worker["pid"], birth=worker["birth"], requested=1, verified=True,
                            originalIdentityLive=not home, observedBirth=0 if home else worker["birth"],
                            originalIdentityGone=home, readBytes=0 if home else 100, readErrno=3 if home else 0)
            sample = dict(verified=True, worker=observed, hostUnchanged=True, originalInventoryRestored=home,
                          observedSpaceInventory=[11] if home else [11,12,13], windows=windows)
            if home:
                sample.update(managedBefore=copy.deepcopy(self.topology), managedAfter=copy.deepcopy(self.topology),
                              originalManagedTopologyRestored=True)
            start = (15 if departed else 1 if worker["hostPID"] == 100 else 5 if home else 3)
            return dict(schema=1, status="INDEPENDENT_READBACK_PASS", mode=mode, nonce=self.nonce, windowWrites=0, cleanup=home,
                        observations=[dict(sample, uptime=start+i) for i in (0,0.2)])
        normal_worker, crash_worker, restart_worker = (worker(host) for host in (100, 200, 300))
        def returned(w, end=False):
            wal = save(("after-restart" if end else "after-normal") + "-released-wal.json", dict(version=1,owned=[]))
            files = {w["path"]: {"sha256": w["sha256"]}, w["diagnostic"]: {"sha256": w["diagnosticSHA256"]},
                     "stage-visibility-v1.json": {"sha256": wal}}
            return dict(profile=profile, enrolledProfile=profile, confirmed=True, failures=[], workers=[w],
                        matchingHostWorkers=[w], directoryIdentity=dict(inode=1, device=2, path=profile),
                        ledgers=[dict(sha256=wal)], hostConfigurationSHA256="5"*64, physicalReadbacks=[reads(w, "home", end)],
                        authorityAfterReturn=dict(files=files, terminalWorkers=1, wal="released"))
        self.final = returned(restart_worker, True)
        self.prior = returned(normal_worker)
        self.restart = dict(status="PASS", hostExit=0, cleanup=True, started=True, hostPID=300, profile=profile,
                            sameProfileSelection="PASS", actualR4Inputs=2, originalLedgerUnchanged=True,
                            ledgerBeforeRestartSHA256=self.ledger, profileReturn=self.final)
        self.crash = dict(status="PASS", cleanup=True, restartReceipt=self.restart, hostKilled=True, hostExit=-9,
                          helperSignalSent=False, actualR4Inputs=1, crashRecovery=dict(status="PASS", cleanup=True),
                          normalProfileReturn=self.prior, heldPhysicalReadback=reads(crash_worker,"held"),
                          retainedProfile=dict(directoryIdentity=self.prior["directoryIdentity"], host=dict(pid=200, birth=250),
                               ledgerSHA256=self.ledger, hostConfigurationSHA256="5"*64, workerLifecycleSHA256=crash_worker["sha256"]),
                          crashedWorkerTerminal=dict(confirmed=True, errors=[], workers=[crash_worker]))
        self.after = reads(crash_worker, "home")
        self.last = self.final["physicalReadbacks"][0]
        common = dict(nonce=self.nonce, profile=profile, cleanup=True, actualR4Inputs=3, foreignWindowReadback=True,
                      stageWindowShutdown=dict(released=True), shutdownReturnReadback=dict(confirmed=True, observations=[{},{}]),
                      newWindowLifecycle="PASS", windowCloseLifecycle="PASS", applicationExitLifecycle="PASS")
        closed = dict(number=65, pid=30, birth=80, cgPresence=0, axWindowsRead=0, axWindowsComplete=True,
                      ownerUnchangedAfterAX=True, axWindowAbsentInCompleteRead=True, axWindowNumbers=[60,61], originalOwnerGenerationExited=False)
        exited = dict(number=62, pid=40, birth=90, cgPresence=0, originalOwnerGenerationExited=True,
                      axAbsenceBasis="originalOwnerGenerationExited")
        focus = dict(required=True, verified=True, frontUnchanged=True, expectedPID=30, frontPIDBefore=30,
                     frontPID=30, focusedWindow=65, expectedWindow=65, focusedElementTypeConfirmed=True,
                     rootTimeoutSetError=0, focusedWindowRead=0, focusedTimeoutSetError=0)
        self.events = [dict(phase="lifecycleAutomaticArrival", window=65, uptime=7, commandAcknowledged=True, status="PASS",
                            laterR4InputsIssued=False, observations=[dict(uptime=t, focus=focus) for t in (6,6.5)]),
                       dict(phase="lifecycleArrivalBoundBeforeNextInput", pid=30, birth=80, window=65, uptime=8, group=str(uuid.uuid4())),
                       dict(phase="lifecycleWindowClosed", commandAcknowledged=True, window=65, uptime=9,
                            observations=[dict(closed,uptime=t) for t in (8.2,8.5)]),
                       dict(phase="lifecycleApplicationExited", commandAcknowledged=True, pid=40, birth=90, uptime=10,
                            observations=[dict(exited,uptime=t) for t in (8,9)])]
        self.life = dict(common, purpose="restartLifecycle", status="PRODUCT_LIFECYCLE_PASS", hostPID=300, hostBirth=350,
                         sameProfileSelection=dict(hostPID=300,hostBirth=350,status="PASS",inputs=2),
                         lifecycleAutomaticArrival="PASS", lifecycleNewCardSwitch="PASS", events=self.events)
        self.full = dict(common, purpose="product", productScenario="full", status="PRODUCT_R4_PASS", hostPID=100,
                         hostBirth=150, yellowButtonRouting="PASS", groupMergeSplit="PASS", hostCrashRecovery="PASS",
                         sameProfileRestart="PASS", hostCrashReceipt=self.crash, lifecycleReceipt=self.life, lifecycleProcess=dict(exit=0))
        native = []
        for index, phase in enumerate(("missionControl", "nativeDesktopSwitch", "appExpose")):
            start = .1 + index * .2
            def pair(entering):
                rows = []
                for i, pid in enumerate((30,30,40)):
                    visible = phase == "missionControl" if entering else i == 0
                    rows.append(dict(pid=pid,number=60+i,home=11,space=11 if entering or visible else 11+i,
                        homeRequired=entering or visible,onScreen=visible,visibilityMatched=True,
                        frameRequired=not entering,framePreserved=not entering,frame=[100,100,200,300]))
                receiver = dict(focus, expectedWindow=60, focusedWindow=60) if not entering else dict(required=False)
                return [dict(uptime=start+(.01 if entering else .05)+offset,
                             windows=copy.deepcopy(rows),focus=receiver) for offset in (0,.02)]
            event = dict(phase=phase,uptime=start+.08,focusedGroupAutomaticallyResumed=True,
                         focusedWindow=60,entryObservations=pair(True),resumeObservations=pair(False))
            if phase == "nativeDesktopSwitch":
                event.update(source=11,destination=1,outboundInputIssued=True,arrivedAtDestination=True,
                             inboundInputIssued=True,returnedToSource=True,sourceWindowMembershipPreserved=True,
                             input="existing Control-arrow system shortcut; physical trackpad gesture not asserted")
            else:
                event.update(realWindowsReturned=True,overviewReading=dict(mode=1,
                    evidence="signedDockMCIdentifier" if phase == "missionControl" else "signedDockAppExposeIdentifier"))
                event.update(dict(exposed=True,ordinaryReturned=True) if phase == "missionControl" else
                             dict(inputIssued=True,nativeOverviewObserved=True,appExposeSubtypeConfirmed=True))
            native.append(event)
        self.full.update(events=native,desktopGestures="NOT_RUN",missionControl="PASS",nativeDesktopSwitch="PASS",appExpose="PASS")
    def check(self):
        for name, value in (("full",self.full), ("crash",self.crash), ("return",self.after),
                            ("last",self.last), ("life",self.life), ("restart",self.restart)):
            (self.root / (name + ".json")).write_text(json.dumps(value))
        verified = []
        verify_lifecycle({k:{"raw":v} for k,v in self.paths.items()}, self.root, set(self.paths.values()) | self.raw_paths, {}, lambda worker, _: verified.append(worker["pid"]))
        self.assertEqual(verified, [203,103,303])
    def test_complete_three_hosts_and_three_physical_returns(self):
        self.check()

    def test_unmanaged_inventory_changes_do_not_veto_original_window_and_worker_return(self):
        for index, read in enumerate([self.after, self.last, *self.prior["physicalReadbacks"]]):
            for offset, sample in enumerate(read["observations"]):
                sample["observedSpaceInventory"] = [11, 80 + index * 2 + offset]
                sample["originalInventoryRestored"] = False
        self.check()

    def test_managed_navigation_and_owned_slots_must_still_return(self):
        first, second = self.after["observations"]
        for field, value in (("managedBefore", []), ("managedAfter", []),
                             ("originalManagedTopologyRestored", False)):
            with self.subTest(field=field), patch.dict(first, {field:value}), self.assertRaises(ValueError):
                self.check()
        changed = copy.deepcopy(self.topology)
        changed[0]["spaces"][0]["current"] = 0
        with patch.dict(first, managedBefore=changed, managedAfter=changed), \
                patch.dict(second, managedBefore=changed, managedAfter=changed), self.assertRaises(ValueError):
            self.check()
        for sample in self.after["observations"]:
            sample["observedSpaceInventory"] = [11, 12]
            sample["originalInventoryRestored"] = False
        with self.assertRaisesRegex(ValueError, "held checkpoint"):
            self.check()

    def test_native_automation_never_claims_physical_trackpad_feel(self):
        self.check()
        self.assertEqual(self.full["desktopGestures"], "NOT_RUN")
        self.full["desktopGestures"] = "PASS"
        with self.assertRaisesRegex(ValueError,"physical trackpad"):
            self.check()

    def test_each_native_transition_requires_its_original_entry_return_and_exact_focus(self):
        for event in self.full["events"]:
            phase = event["phase"]
            for obj, field, value in ((self.full,phase,"NOT_RUN"), (event,"entryObservations",[]),
                    (event,"resumeObservations",[]), (event,"focusedGroupAutomaticallyResumed",False),
                    (event["entryObservations"][0]["windows"][0],"pid",99),
                    (event["entryObservations"][1]["windows"][1],"space",99),
                    (event["resumeObservations"][0]["windows"][0],"home",99),
                    (event["resumeObservations"][1]["windows"][1],"visibilityMatched",False),
                    (event["resumeObservations"][1]["focus"],"focusedWindow",62)):
                with self.subTest(phase=phase,field=field):
                    saved = obj[field]; obj[field] = value
                    with self.assertRaises(ValueError): self.check()
                    obj[field] = saved
        for phase, field, value in (("missionControl","ordinaryReturned",False),
                ("nativeDesktopSwitch","sourceWindowMembershipPreserved",False),
                ("nativeDesktopSwitch","source",99), ("nativeDesktopSwitch","destination",11),
                ("appExpose","appExposeSubtypeConfirmed",False)):
            event = next(e for e in self.full["events"] if e["phase"] == phase)
            with self.subTest(phase=phase,field=field),patch.dict(event,{field:value}),self.assertRaises(ValueError):
                self.check()

    def test_overview_animation_is_not_an_original_window_identity_change(self):
        for event in self.full["events"]:
            if event["phase"] == "nativeDesktopSwitch": continue
            for sample in event["entryObservations"]:
                for row in sample["windows"]:
                    row.update(frame=[18,208,322,281],framePreserved=False,frameRequired=False)
        self.check()

    def add_returned_phase_baseline(self):
        topology = self.topology
        actual = self.after["observations"][0]["windows"]
        enrolled = [dict(pid=r["pid"],birth=r["birth"],number=r["number"],frame=list(r["expectedFrame"]),
                         executable=f'/fixture/{r["pid"]}',directory=f'/fixture/{r["pid"]}/data',index=i if i<2 else 0)
                    for i,r in enumerate(actual)]
        def baseline(rows, inventory):
            observations = copy.deepcopy(actual)
            for sample, target in zip(observations, rows):
                sample["expectedFrame"] = sample["observedFrame"] = list(target["frame"])
            sample = dict(verified=True,originalInventoryRestored=True,originalManagedTopologyRestored=True,
                          inventoryBefore=inventory,inventoryAfter=inventory,managedBefore=topology,managedAfter=topology,
                          windows=observations)
            return dict(nonce=self.nonce,status="FOREIGN_BASELINE_OBSERVED",engineCreated=False,cleanup=True,
                        qualificationGranted=False,foreignProcesses=True,R4ProductPath="NOT_RUN",
                        windowWrites=0,setupAXWrites=0,fixtureFocusCommands=0,ordinaryHome=11,enrolledWindows=rows,
                        originalSpaceInventory=inventory,originalManagedDesktopTopology=topology,
                        baselineFinalObservations=[copy.deepcopy(sample) for _ in range(2)])
        initial = copy.deepcopy(enrolled)
        initial[2]["frame"] = [400,100,200,300]
        self.crash["initialBaseline"] = baseline(initial, [11])
        self.crash["normalReturnBaseline"] = baseline(enrolled, [11,44])
        for read in [self.after, self.crash["heldPhysicalReadback"], self.last, *self.prior["physicalReadbacks"]]:
            for sample in read["observations"]:
                sample["observedSpaceInventory"] = sorted(set(sample["observedSpaceInventory"]) | {44})
        self.full.update(fixtureLayout="automatic",automaticLayoutReadbackRequired=True,
                         shutdownLayoutBaseline=dict(confirmed=True,source="twoCurrentPhysicalReads",
                                                     windows=[dict(r,home=11) for r in enrolled]))
        rows = [dict(pid=r["pid"],number=r["number"],frame=r["frame"],home=11,space=11,
                     frameRequired=True,framePreserved=True,homeRequired=True,visibilityMatched=True,onScreen=True)
                for r in enrolled]
        self.full["shutdownReturnReadback"] = dict(confirmed=True,observations=[dict(windows=copy.deepcopy(rows)) for _ in range(2)])

    def test_each_signed_phase_uses_its_real_layout_after_complete_normal_return(self):
        self.add_returned_phase_baseline()
        frozen = copy.deepcopy(self.crash["initialBaseline"])
        with patch("r4_lifecycle_gate.verify_worker_grant") as grants:
            self.check()
        frames = {c.kwargs["phase"]:c.kwargs["windows"][(40,90,62)][0] for c in grants.call_args_list}
        self.assertEqual(frames,dict(product=(400,100,200,300),hostCrash=(100,100,200,300),restartLifecycle=(100,100,200,300)))
        self.assertEqual(self.crash["initialBaseline"], frozen)

    def test_new_baseline_does_not_hide_identity_topology_or_physical_return_failures(self):
        self.add_returned_phase_baseline()
        boundary = self.crash["normalReturnBaseline"]
        row = boundary["baselineFinalObservations"][1]["windows"][2]
        physical = self.full["shutdownReturnReadback"]["observations"][1]["windows"][2]
        for obj, field, value in ((boundary,"originalSpaceInventory",[11,44,45]),
                (boundary,"originalManagedDesktopTopology",[]),
                (boundary["enrolledWindows"][2],"birth",91),
                (boundary["enrolledWindows"][2],"executable","/other"),
                (row,"geometryPreserved",False),(row,"observedFrame",[400,100,200,300]),
                (physical,"onScreen",False),(physical,"frame",[400,100,200,300]),
                (self.prior,"confirmed",False)):
            with self.subTest(field=field):
                saved=copy.deepcopy(obj[field]); obj[field]=value
                with self.assertRaises(ValueError): self.check()
                obj[field]=saved
        del self.crash["initialBaseline"]
        with self.assertRaises(ValueError): self.check()
    def test_rejects_wrong_identity_inventory_and_false_absence(self):
        row = self.after["observations"][0]
        for obj, field, value in ((self.crash,"helperSignalSent",True),
                (self.restart,"ledgerBeforeRestartSHA256","8"*64),
                (self.prior,"enrolledProfile","/wrong"),(self.last,"nonce",str(uuid.uuid4())),
                (self.final["authorityAfterReturn"],"wal","absent"),
                (row,"observedSpaceInventory",[91]), (row["worker"],"readErrno",1), (row["worker"], "requested", 1.0),
                (row["windows"][1],"observedFrame",[0,0,200,300]), (row["windows"][0],"windowSpaceCount",2),
                (self.events[0],"laterR4InputsIssued",True), (self.events[2]["observations"][1],"axWindowsRead",-25204),
                (self.events[3]["observations"][1],"originalOwnerGenerationExited",False)):
            with self.subTest(field=field):
                saved=copy.deepcopy(obj[field])
                obj[field]=value
                with self.assertRaises(ValueError):
                    self.check()
                obj[field]=saved
    def test_original_worker_log_and_journal_must_be_indexed_and_unchanged(self):
        log = Path(self.crash["crashedWorkerTerminal"]["workers"][0]["diagnostic"])
        self.raw_paths.remove(str(log))
        with self.assertRaisesRegex(ValueError, "original indexed receipt missing"):
            self.check()
        self.raw_paths.add(str(log))
        with (self.root / "ledger-before-crash.json").open("ab") as raw:
            raw.write(b" ")
        with self.assertRaisesRegex(ValueError, "original indexed receipt missing"):
            self.check()
    def test_other_run_aggregate_cannot_replace_raw_crash(self):
        self.full["hostCrashReceipt"] = dict(self.crash, helperSignalSent=True)
        with self.assertRaisesRegex(ValueError, "different runs"):
            self.check()

if __name__ == "__main__":
    unittest.main()
