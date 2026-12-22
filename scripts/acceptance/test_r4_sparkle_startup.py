import unittest
from r4_sparkle_startup import selected_tree


class SelectionReadbackTests(unittest.TestCase):
    def test_only_the_enrolled_update_controls_leave_the_vm(self):
        original = {
            "truncated": False,
            "nodes": [
                {
                    "identifier": "settings-nav-app",
                    "role": "AXButton",
                    "description": "private fixture contents",
                    "enabled": True,
                },
                {"identifier": "private-custom-control", "role": "AXTextField", "value": "private fixture contents"},
                {
                    "identifier": "np.update.status",
                    "value": "https://example.invalid/private",
                    "role": "AXStaticText",
                },
            ],
        }
        result = selected_tree(original)
        self.assertEqual(result["nodes"], 3)
        self.assertEqual([row["id"] for row in result["controls"]], ["settings-nav-app", "np.update.status"])
        self.assertNotIn("private", str(result))


if __name__ == "__main__":
    unittest.main()
