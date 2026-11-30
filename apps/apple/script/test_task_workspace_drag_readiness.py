import unittest
from task_workspace_drag_readiness import SERVICE, SERVICE_TARGET, ready_listeners, running_pid


class DragServiceReadinessTests(unittest.TestCase):
    def event(self, suffix, pid=42, listener=True):
        return {
            "processID": pid,
            "processImagePath": "/RuntimeRoot/System/Library/PrivateFrameworks/DragUI.framework/Support/druid",
            "subsystem": "com.apple.xpc", "category": "connection",
            "eventMessage": "[0x1] activating connection: mach=true listener="
                + ("true" if listener else "false")
                + " peer=false name=" + SERVICE + "." + suffix,
        }

    def test_requires_both_actual_listeners_from_exact_daemon(self):
        source, destination = self.event("source"), self.event("destination")
        self.assertEqual(set(ready_listeners([source, destination], 42)), {"source", "destination"})
        for invalid in (
            [source], [self.event("source", pid=41), destination],
            [self.event("source", listener=False), destination],
            [dict(source, processImagePath="/tmp/other"), destination],
        ):
            self.assertNotEqual(set(ready_listeners(invalid, 42)), {"source", "destination"})

    def test_requires_same_running_service_identity(self):
        text = SERVICE_TARGET + " = {\n state = running\n pid = 42\n}"
        self.assertEqual(running_pid(text), 42)
        self.assertIsNone(running_pid(text.replace("state = running", "state = waiting")))
        self.assertIsNone(running_pid(text.replace(SERVICE_TARGET, "user/501/other")))
        self.assertNotEqual(running_pid(text.replace("pid = 42", "pid = 43")), 42)


if __name__ == "__main__":
    unittest.main()
