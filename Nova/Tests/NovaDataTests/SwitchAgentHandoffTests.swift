import XCTest
@testable import NovaData

final class SwitchAgentHandoffTests: XCTestCase {
    func testHandoffPassesOriginalRequestAndPhotoIntent() async throws {
        let tool = SwitchAgentTool(perform: { name, request, photo in
            "\(name)|\(request ?? "")|\(photo)"
        })
        let result = try await tool.invoke(argumentsJSON: #"{"agent":"Ivy","request":"What is wrong with this maple?","capture_photo":true}"#)
        XCTAssertEqual(result, "Ivy|What is wrong with this maple?|true")
    }

    func testNameOnlyHandoffDoesNotCapture() async throws {
        let tool = SwitchAgentTool(perform: { name, request, photo in
            "\(name)|\(request == nil)|\(photo)"
        })
        let result = try await tool.invoke(argumentsJSON: #"{"agent":"Max"}"#)
        XCTAssertEqual(result, "Max|true|false")
    }
}
