import copy
import unittest
from evaluate import ENGINE_CHECKS, LIFECYCLE_CHECKS, SYSTEM_CHECKS, attach_lifecycle, evaluate


class EvidenceTests(unittest.TestCase):
    def setUp(self):
        self.engine = {"status": "FOREIGN_ENGINE_PASS", "cleanup": True, "foreignProcesses": True, "windowWrites": 12,
                       "targetEnvironment": {"kernelBuild": "26A428", "sipEnabled": True, "exactTarget": True},
                       "checks": {name: {"status": "PASS"} for name in ENGINE_CHECKS}}

    def test_full_run_rejects_missing_restart_or_partial_lifecycle(self):
        from evaluate import full_run_passed
        result = dict.fromkeys(SYSTEM_CHECKS, "PASS")
        result.update(R4ProductPath="PASS", desktopGestures="NOT_RUN", productReceipt={
            "sameProfileRestart": "PASS",
            "hostCrashReceipt": {"status": "PASS", "cleanup": True,
                                 "restartReceipt": {"status": "PASS", "cleanup": True}},
            "lifecycleReceipt": {"status": "PRODUCT_LIFECYCLE_PASS", "actualR4Inputs": 9, "cleanup": True}})
        self.assertTrue(full_run_passed(result))
        for key in ("hostCrashRecovery", *LIFECYCLE_CHECKS):
            for value in ("NOT_RUN", "UNKNOWN", "BLOCKED", "FAIL", None):
                self.assertFalse(full_run_passed(dict(result, **{key: value})))
        receipt = result["productReceipt"]
        receipt["lifecycleReceipt"]["actualR4Inputs"] = 0
        self.assertFalse(full_run_passed(result))
        receipt["lifecycleReceipt"]["actualR4Inputs"] = 9
        receipt["sameProfileRestart"] = "UNKNOWN"
        self.assertFalse(full_run_passed(result))

    def test_own_window_and_no_dispatch_never_become_foreign(self):
        for key, value in (("status", "OWN_FIXTURE_PASS"), ("foreignProcesses", False), ("foreignProcesses", 1), ("windowWrites", 0)):
            record = dict(self.engine, **{key: value})
            self.assertNotEqual(evaluate(record)["engine"], "PASS")

    def test_runner_os_and_sip_do_not_substitute_for_exact_target(self):
        for patch in ({"kernelBuild": "25G332"}, {"sipEnabled": False}, {"exactTarget": False},
                      {"sipEnabled": 1}, {"exactTarget": 1}):
            record = copy.deepcopy(self.engine)
            record["targetEnvironment"].update(patch)
            result = evaluate(record)
            self.assertEqual(result["engine"], "PASS")
            self.assertEqual(result["exactTargetEngine"], "NOT_PROVEN")

    def test_cleanup_and_each_window_observation_are_required(self):
        for key in ENGINE_CHECKS:
            record = copy.deepcopy(self.engine)
            record["checks"][key] = {"status": "NOT_RUN"}
            self.assertNotEqual(evaluate(record)["engine"], "PASS")
        self.assertNotEqual(evaluate(dict(self.engine, cleanup=False))["engine"], "PASS")

    def test_legacy_held_peer_refusal_is_a_negative_case_and_never_a_yellow_success(self):
        record = copy.deepcopy(self.engine)
        record.update(ordinaryHome=12, enrolledWindows=[dict(pid=20, birth=200, number=54),
                      dict(pid=20, birth=200, number=55), dict(pid=30, birth=300, number=56)])
        record["checks"]["yellowButton"] = dict(status="BLOCKED", reason="requiresOriginalWorkerOwnerVisibilityJournal")
        record["checks"]["yellowButtonGuardedRefusal"] = dict(status="PASS")
        record["legacyOwnerVisibilityRefusal"] = dict(driver="inProcessCandidateABI", status="REFUSED_AND_RETURNED",
            ownerVisibilityJournalAvailable=False, positiveYellowVerified=False, originalMinimized=True,
            inputUnchanged=True, refusedOnOriginalHome=True, targetReturnedWithTwoPhysicalReads=True,
            bystandersPreserved=True, applicationStayedVisible=True, target=dict(pid=20,birth=200,number=54),
            heldPeer=dict(number=55,parking=21),home=12,ownedBefore=2,
            request=dict(operation=14,status=2,detail=218,nativeSpace=0,owned=2))
        result = evaluate(record)
        self.assertEqual(result["engine"], "PASS")
        self.assertEqual(result["engineYellowButton"], "BLOCKED")
        self.assertEqual(result["engineYellowGuardedRefusal"], "PASS")
        self.assertEqual(result["yellowButtonRouting"], "NOT_RUN")
        self.assertEqual(result["overall"], "INCOMPLETE")
        for defect in ("accepted", "wrongFailure", "noReturn", "wrongBirth", "wrongPeer", "noBystanders",
                       "ownerHidden", "integerVisibility", "inputChanged", "promotedYellow", "noCleanup", "missingProof"):
            bad = copy.deepcopy(record)
            proof = bad["legacyOwnerVisibilityRefusal"]
            if defect == "accepted": proof["request"]["status"] = 0
            elif defect == "wrongFailure": proof["request"]["detail"] = 209
            elif defect == "noReturn": proof["targetReturnedWithTwoPhysicalReads"] = False
            elif defect == "wrongBirth": proof["target"]["birth"] += 1
            elif defect == "wrongPeer": proof["heldPeer"]["number"] = 56
            elif defect == "noBystanders": proof["bystandersPreserved"] = False
            elif defect == "ownerHidden": proof["applicationStayedVisible"] = False
            elif defect == "integerVisibility": proof["applicationStayedVisible"] = 1
            elif defect == "inputChanged": proof["inputUnchanged"] = False
            elif defect == "promotedYellow": bad["checks"]["yellowButton"] = dict(status="PASS")
            elif defect == "noCleanup": bad["cleanup"] = False
            else: del bad["legacyOwnerVisibilityRefusal"]
            with self.subTest(defect=defect):
                self.assertNotEqual(evaluate(bad)["engine"], "PASS")

    def test_compilation_or_engine_success_cannot_prove_r4(self):
        result = evaluate(self.engine, {"status": "PRODUCT_R4_PASS", "cleanup": True, "actualR4Inputs": 0,
                                        "foreignWindowReadback": True})
        self.assertEqual(result["engine"], "PASS")
        self.assertNotEqual(result["R4ProductPath"], "PASS")
        self.assertEqual(result["overall"], "INCOMPLETE")

    def test_whole_product_requires_the_system_interaction_receipts(self):
        product = {"status": "PRODUCT_R4_PASS", "cleanup": True, "actualR4Inputs": 3, "foreignWindowReadback": True}
        self.assertEqual(evaluate(self.engine, product)["overall"], "INCOMPLETE")
        product.update({key: "PASS" for key in SYSTEM_CHECKS})
        self.assertEqual(evaluate(self.engine, product)["overall"], "PASS")
        for key in SYSTEM_CHECKS:
            for unconfirmed in ("FAIL", "BLOCKED", "NOT_RUN", "UNKNOWN"):
                self.assertEqual(evaluate(self.engine, dict(product, **{key: unconfirmed}))["overall"], "INCOMPLETE")
        self.assertFalse(evaluate(self.engine, product)["qualificationGranted"])

    def test_platform_foreign_roundtrip_cannot_promote_the_engine_or_product(self):
        platform = {"status": "PLATFORM_FOREIGN_PASS", "scope": "platform-only-mechanism",
                    "cleanup": True, "foreignProcesses": True, "completedForeignCycles": 2,
                    "windowWrites": 4, "createdSpace": 20, "numericHome": 1, "qualificationGranted": False,
                    "engineStateMachine": "NOT_RUN", "R4ProductPath": "NOT_RUN"}
        result = evaluate({"status": "BLOCKED"}, platform_diagnostic=platform)
        self.assertEqual(result["platformForeignMechanism"], "PASS")
        self.assertEqual(result["engine"], "BLOCKED")
        self.assertEqual(result["R4ProductPath"], "NOT_RUN")
        self.assertEqual(result["exactTargetEngine"], "NOT_PROVEN")
        self.assertEqual(result["overall"], "INCOMPLETE")
        self.assertFalse(result["qualificationGranted"])
        for key, value in (("cleanup", False), ("foreignProcesses", 1), ("completedForeignCycles", 1),
                           ("windowWrites", 0), ("engineStateMachine", "PASS")):
            malformed = dict(platform, **{key: value})
            self.assertEqual(evaluate({"status": "BLOCKED"}, platform_diagnostic=malformed)["platformForeignMechanism"], "UNKNOWN")

    def test_later_card_success_does_not_replace_failed_automatic_creation(self):
        main = {"status": "PRODUCT_R4_PASS", "cleanup": True, "actualR4Inputs": 9, "foreignWindowReadback": True,
                **{key: "PASS" for key in SYSTEM_CHECKS if key not in LIFECYCLE_CHECKS}}
        later = {"purpose": "lifecycle", "status": "FAIL", "cleanup": True, "actualR4Inputs": 6,
                 "foreignWindowReadback": True, "newWindowLifecycle": "FAIL", "windowCloseLifecycle": "PASS",
                 "applicationExitLifecycle": "PASS", "lifecycleAutomaticArrival": "FAIL", "lifecycleNewCardSwitch": "PASS"}
        combined = attach_lifecycle(main, later, {"exit": 1})
        self.assertEqual(combined["actualR4Inputs"], 9)
        self.assertEqual(combined["newWindowLifecycle"], "FAIL")
        self.assertEqual(combined["windowCloseLifecycle"], "PASS")
        self.assertEqual(evaluate(self.engine, combined)["R4ProductPath"], "PASS")
        self.assertEqual(evaluate(self.engine, combined)["overall"], "INCOMPLETE")
        inconsistent = attach_lifecycle(main, dict(later, newWindowLifecycle="PASS"), {"exit": 1})
        self.assertEqual(inconsistent["newWindowLifecycle"], "UNKNOWN")

    def test_lifecycle_requires_terminal_cleanup_and_preserves_prior_r4_failure(self):
        later = {"purpose": "lifecycle", "status": "PRODUCT_LIFECYCLE_PASS", "cleanup": True,
                 "actualR4Inputs": 6, "foreignWindowReadback": True, "lifecycleAutomaticArrival": "PASS",
                 "lifecycleNewCardSwitch": "PASS", **{key: "PASS" for key in LIFECYCLE_CHECKS}}
        prior = {"status": "FAIL", "cleanup": True, "reason": "R4SwitchReadbackFailed", "hostCrashRecovery": "NOT_RUN"}
        combined = attach_lifecycle(prior, later, {"exit": 0})
        self.assertEqual(combined["status"], "FAIL")
        self.assertEqual(combined["reason"], prior["reason"])
        self.assertEqual(combined["hostCrashRecovery"], "NOT_RUN")
        self.assertEqual(evaluate(self.engine, combined)["R4ProductPath"], "FAIL")
        for receipt, process in ((dict(later, cleanup=False), {"exit": 0}), (later, {"exit": -9}), (later, {})):
            incomplete = attach_lifecycle(prior, receipt, process)
            self.assertTrue(all(incomplete[key] == "UNKNOWN" for key in LIFECYCLE_CHECKS))


if __name__ == "__main__":
    unittest.main()
