// The five MCP tools (eng D2) and their input schemas. Descriptions are written for the agent.
import Foundation

public enum ToolCatalog {
    public static let postconditions = [
        "text_visible", "app_frontmost", "app_running", "app_installed", "file_exists", "download",
        "volume_mounted", "ax_value", "window_title", "screen_changed",
    ]

    public static let instructions = """
        over-the-shoulder guides the user through steps they must do by hand on their Mac. \
        Call start_guide once, then one guide_step per action. guide_step blocks while the user works; \
        if it returns status "pending", call wait(step_id) to keep waiting. If a step returns stuck, wrong \
        or target_not_found, call look() and send a corrected step. Call end_guide when finished.
        """

    public static func definitions(includeSpike: Bool = false, includeDemo: Bool = false) -> [[String: Any]] {
        var tools: [[String: Any]] = [
            tool("start_guide",
                 "Start a guide session before any steps. Lights the 'seeing your screen' indicator. Returns session_id.",
                 ["goal": str("What the user is trying to get done, in plain words.")], required: ["goal"]),
            tool("guide_step",
                 "Show one step: a card with `say`, a pointer at `target`, and watch until `done_when` holds. Blocks up to ~\(Int(StepSpec.callDeadline)) s; returns status done | stuck | wrong | skipped | ended | pending | target_not_found | ambiguous. On pending, call wait(step_id).",
                 [
                    "say": str("The instruction shown to the user, one short sentence."),
                    "why": str("Optional: why this step matters, shown under the instruction."),
                    "target": [
                        "type": "object",
                        "description": "Where to point. Tried in order: ax_label, text, then xy from a look() snapshot.",
                        "properties": [
                            "ax_label": str("Accessibility label of the control, e.g. \"Open Anyway\"."),
                            "text": str("Visible text on or next to the control."),
                            "near": str("Disambiguates: text that is close to the target."),
                            "xy": [
                                "type": "object",
                                "properties": ["snapshot_id": str("From look()."), "x": num("Pixel x in that image."), "y": num("Pixel y in that image.")],
                                "required": ["snapshot_id", "x", "y"],
                            ],
                        ],
                    ],
                    "done_when": [
                        "type": "object",
                        "description": "The postcondition that proves the step happened.",
                        "properties": [
                            "kind": ["type": "string", "enum": postconditions],
                            "value": str("Text, app name, path or volume name the check looks for."),
                            "label": str("For ax_value: the control's label."),
                            "equals": str("For ax_value: the expected value."),
                            "contains": str("For window_title: a substring."),
                        ],
                        "required": ["kind"],
                    ],
                    "allow": ["type": "array", "items": ["type": "string"], "description": "Labels the user may click on the way without it counting as a wrong click."],
                    "stall_s": num("Seconds with no progress before returning stuck (default \(Int(StepSpec.defaultStall)))."),
                    "timeout_s": num("Overall limit for this step across wait calls (default \(Int(StepSpec.defaultTimeout)))."),
                 ], required: ["say", "done_when"]),
            tool("wait",
                 "Keep waiting on a step that returned pending. Blocks up to ~\(Int(StepSpec.callDeadline)) s and returns the same statuses as guide_step.",
                 ["step_id": str("From the pending result.")], required: ["step_id"]),
            tool("look",
                 "Screenshot the user's screen (private apps and this overlay are hidden) plus on-screen text and controls. Returns snapshot_id for target.xy.",
                 [:], required: []),
            tool("end_guide",
                 "End the guide session when the user has finished (or wants to stop): shows 'All done' with your summary for 3 s, then hides the overlay and turns off the 'seeing your screen' indicator.",
                 ["summary": str("What got done, in a few words (e.g. \"Your Jam is live\"). Shown under All done.")], required: []),
        ]
        if includeSpike {
            tools.append(tool("spike_block", "Transport spike only: block for `seconds`, logging when the client gives up.",
                              ["seconds": num("How long to block.")], required: ["seconds"]))
        }
        if includeDemo {
            tools.append(tool("demo_click", "Test fixture only (--demo): post a real mouse click at global screen points.",
                              ["x": num("Global x in points."), "y": num("Global y in points.")], required: ["x", "y"]))
            tools.append(tool("demo_state", "Test fixture only (--demo): the active step and where the pointer is (global points).",
                              [:], required: []))
        }
        return tools
    }

    static func tool(_ name: String, _ description: String, _ props: [String: Any], required: [String]) -> [String: Any] {
        ["name": name, "description": description,
         "inputSchema": ["type": "object", "properties": props, "required": required, "additionalProperties": false]]
    }

    static func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
    static func num(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
}
