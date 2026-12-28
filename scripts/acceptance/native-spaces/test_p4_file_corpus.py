from array import array
import importlib
import json
from pathlib import Path
import random
import subprocess
import tempfile
import unittest
from unittest.mock import patch

corpus=importlib.import_module("p4-file-corpus")


class DigitalOnsetEvidence(unittest.TestCase):
    def signal(self):
        rng=random.Random(41)
        return array("h",[0]*320+[rng.randint(-4500,4500) for _ in range(12000)])

    def test_identical_first_signal_and_truncated_first_block(self):
        data=self.signal();first=corpus.first_voicing(data)
        self.assertEqual(corpus.alignment(data,data,first)["offsetFrames"],0)
        self.assertEqual(corpus.alignment(data,data[1200:],first)["status"],"FAIL")
        self.assertTrue(corpus.whole_pcm(data,data)["identical"])
        self.assertFalse(corpus.whole_pcm(data,data[1:])["identical"])

    def test_unrelated_signal_and_silence_cannot_prove_onset(self):
        data=self.signal();first=corpus.first_voicing(data)
        self.assertEqual(corpus.alignment(data,array("h",reversed(data)),first)["status"],"UNKNOWN")
        self.assertEqual(corpus.alignment(data,array("h",[0]*len(data)),first)["status"],"UNKNOWN")
        altered=array("h",data);altered[3]+=1
        proof=corpus.whole_pcm(data,altered)
        self.assertNotEqual(proof["sourceSHA256"],proof["savedSHA256"])
        self.assertEqual(proof["first320SamplesMaxDelta"],1)

class ProfessionalQualityEvidence(unittest.TestCase):
    def test_failed_record_reports_only_observed_model_facts_and_never_scores(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(corpus.subprocess, "run",
                return_value=subprocess.CompletedProcess([], 1)):
            folder = Path(tmp)
            path = folder / "record.json"
            for stage in ("resolve", "selection", "replay"):
                with self.subTest(stage=stage):
                    path.write_text(json.dumps(dict(failureStage=stage, route="qwen-small",
                        appleDefaultSupported=True, appleDefaultInstalled=False, error="private text")))
                    with self.assertRaises(ValueError) as failure:
                        corpus.subprocess_case(folder, "record", folder / "fixture", "apple")
                    self.assertEqual(str(failure.exception), "isolated record process returned 1 at " + stage
                        + " selected=qwen-small appleDefaultSupported=True appleDefaultInstalled=False")

    def test_missing_or_untrusted_failure_fields_do_not_imply_an_uninstalled_model(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(corpus.subprocess, "run",
                return_value=subprocess.CompletedProcess([], 1)):
            folder = Path(tmp)
            for data in (None, {}, {"failureStage": "secret"}, {"failureStage": "selection",
                         "route": "private", "appleDefaultSupported": "secret", "appleDefaultInstalled": 0}):
                if data is not None:
                    (folder / "record.json").write_text(json.dumps(data))
                with self.assertRaises(ValueError) as failure:
                    corpus.subprocess_case(folder, "record", folder / "fixture", "apple")
                expected = "isolated record process returned 1"
                self.assertEqual(str(failure.exception), expected + (" at selection" if data and data.get("route") else ""))

    def test_same_source_and_selected_engine_are_required(self):
        write={"sourceSHA256":"generated","route":"qwen-small","appleDefaultInstalled":True}
        reopen={"sourceSHA256":"generated"}
        for model in ("auto","qwen-small"):
            corpus.verify_source("generated",write,reopen,model)
        for model in ("sherpa","apple"):
            with self.assertRaises(ValueError):
                corpus.verify_source("generated",write,reopen,model)
        for phase in (write,reopen):
            phase["sourceSHA256"]="replaced"
            with self.assertRaises(ValueError):
                corpus.verify_source("generated",write,reopen,"auto")
            phase["sourceSHA256"]="generated"
        write.update(route="recordOnly",appleDefaultInstalled=False)
        corpus.verify_source("generated",write,reopen,"apple")
        with self.assertRaises(ValueError):
            corpus.verify_source("generated",write,reopen,"qwen-small")

    def test_numeric_rendering_and_case_can_match_without_hiding_cer(self):
        item=corpus.PROFESSIONAL[0]
        evidence=corpus.professional_score(item,"请核对编号 a172，金额 3,025.50 元。")
        self.assertTrue(evidence["allFactsMatch"])
        self.assertGreater(evidence["contentCER"],0)
        self.assertGreater(evidence["strictCER"],0)
        self.assertTrue(evidence["punctuationSequenceMatches"])

    def test_clause_comma_does_not_hide_or_invent_an_amount(self):
        item=corpus.PROFESSIONAL[0]
        for prefix in ("金额，", "金额, ", "请核对，"):
            evidence=corpus.professional_score(item, prefix+"3025.50元")
            self.assertTrue(evidence["facts"]["金额"])
            self.assertGreater(evidence["strictCER"], 0)
        for prefix in ("1,", "一，", "1,,", "负，", "−,", "不是，", "并非,"):
            self.assertFalse(corpus.professional_score(item, prefix+"3025.50元")["facts"]["金额"])

    def test_similar_but_wrong_identifiers_and_amounts_fail(self):
        item=corpus.PROFESSIONAL[0]
        evidence=corpus.professional_score(item,"请核对编号 AA1720，金额 13025.5元。")
        self.assertFalse(evidence["allFactsMatch"])
        self.assertEqual(evidence["facts"], {"编号":False,"金额":False})
        self.assertFalse(corpus.contains_fact("编号 A1720","A172"))
        self.assertFalse(corpus.contains_fact("金额 13,025.50元","3,025.50元"))
        self.assertFalse(corpus.contains_fact("金额一万三千零二十五元五角","三千零二十五元五角"))
        self.assertFalse(corpus.contains_fact("编号A一七二零","A一七二"))
        self.assertFalse(corpus.contains_fact("金额3025.50元5角","3025.50元"))

    def test_signed_values_extended_ids_and_negations_are_not_matches(self):
        item=corpus.PROFESSIONAL[0]
        for sign in ("-", "−", "负", "負", "－"):
            evidence=corpus.professional_score(item, "编号 A172.9，金额"+sign+"3025.50元。")
            self.assertEqual(evidence["facts"], {"编号":False, "金额":False})
        for text in ("编号不是A172", "编号A172-9", "编号A172/3"):
            self.assertFalse(corpus.contains_fact(text, "A172"))
        for text in ("请勿备份", "不要备份", "禁止备份", "不再备份", "无需进行备份"):
            self.assertFalse(corpus.contains_fact(text, "备份"))
        self.assertFalse(corpus.professional_score(corpus.PROFESSIONAL[2],
            "请把 Swift 代码和 PDF 报告不要备份，然后确认提交。")["allFactsMatch"])

    def test_only_explicitly_equivalent_yuan_jiao_forms_and_keep_edit_evidence(self):
        item=corpus.PROFESSIONAL[0]
        for amount in ("3,025元5角", "3025元五角", "3,025元五角"):
            evidence=corpus.professional_score(item, "请核对编号 A172，金额"+amount+"。")
            self.assertTrue(evidence["allFactsMatch"])
            self.assertGreater(evidence["strictCER"],0)
            self.assertTrue(evidence["syntheticEdits"])
        for amount in ("3,025元6角", "30,25元五角", "13,025元五角", "3025元五角一分", "3025元五分"):
            self.assertFalse(corpus.professional_score(item, "金额"+amount)["facts"]["金额"])
        self.assertEqual(corpus.professional_score(item,item["phrase"])["syntheticEdits"], [])
        self.assertEqual(corpus.synthetic_differences("编号a172","编号a173"),
                         [{"expectedRange":[5,6], "heard":"3"}])

    def test_term_similarity_does_not_pass_and_punctuation_is_separate(self):
        item=corpus.PROFESSIONAL[1]
        evidence=corpus.professional_score(item,"南开大学的粒子物理论文使用蒙特卡洛积分和威尔孙系数")
        self.assertEqual(evidence["facts"], {"机构":True,"术语一":True,"术语二":False})
        self.assertFalse(evidence["punctuationSequenceMatches"])
        bilingual=corpus.professional_score(corpus.PROFESSIONAL[2],"请把 swift 代码和 ｐｄｆ 报告备份，然后确认提交。")
        self.assertTrue(bilingual["allFactsMatch"])

    def test_professional_cases_do_not_change_existing_short_corpus(self):
        short=corpus.selected_cases(False)
        self.assertEqual(len(short),6)
        self.assertEqual(set(x["phrase"] for x in short),set(corpus.cold.PHRASES))
        long=corpus.selected_cases(True)
        self.assertEqual(len(long),6)
        for item in corpus.PROFESSIONAL:
            self.assertEqual({x["condition"] for x in long if x["phrase"]==item["phrase"]},
                             {"clean","noise10dB"})
