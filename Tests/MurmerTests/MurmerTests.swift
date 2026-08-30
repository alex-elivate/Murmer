import Testing
@testable import Murmer

@Test func removesFillerWords() {
    #expect(TextCleaner.clean("Um, so this is, uh, a test.") == "So this is a test.")
    #expect(TextCleaner.clean("Hmm, let me think") == "Let me think")
}

@Test func collapsesStammeredRepeats() {
    #expect(TextCleaner.clean("I I think we we should go") == "I think we should go")
}

@Test func capitalizesSentenceStarts() {
    #expect(TextCleaner.clean("this works. um, really well.") == "This works. Really well.")
}

@Test func leavesCleanTextAlone() {
    #expect(TextCleaner.clean("Send the report by Friday.") == "Send the report by Friday.")
}

@Test func emptyAfterCleaningStaysEmpty() {
    #expect(TextCleaner.clean("um, uh, hmm").isEmpty)
}
