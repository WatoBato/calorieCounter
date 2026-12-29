import Testing
@testable import CalorieCore

@Test func theRoutinesIdComesOutOfItsAddress() {
    for text in [
        "https://api.anthropic.com/v1/claude_code/routines/trig_01AbC/fire", " https://api.anthropic.com/v1/claude_code/routines/trig_01AbC/fire/\n",
        "curl -X POST https://api.anthropic.com/v1/claude_code/routines/trig_01AbC/fire -H", "trig_01AbC", " trig_01AbC\n",
    ] {
        #expect(RoutineClient.Routine.id(in: text) == "trig_01AbC", "\(text)")
    }
}

@Test func nothingElsePassesForARoutine() {
    for text in [
        "", "trig_", "sk-ant-oat01-abc", "banana", "trig_1/../other", "https://claude.ai/code/routines/trig_01AbC",
        "https://api.anthropic.com/v1/claude_code/routines//fire", "https://example.com/v1/claude_code/routines/trig_01AbC/fire",
    ] {
        #expect(RoutineClient.Routine.id(in: text) == nil, "\(text)")
    }
}
