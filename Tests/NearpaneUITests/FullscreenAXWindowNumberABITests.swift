import CReadOnlySpaces
import Testing

struct FullscreenAXWindowNumberABITests {
    @Test(arguments: ["25G332", "25A354", "25A5245a", "26A428", "26A5187e"])
    func acceptsOnlyTheBoundedAXBridgeBuildFamilies(_ build: String) {
        build.withCString { pointer in
            #expect(NPAXWindowNumberABIAllowsBuild(pointer, build.utf8.count + 1) == 1)
        }
    }

    @Test(arguments: ["", "24G332", "27A1", "250G332", "260A428", "26.7.2", "25a332",
                      "25G", "25G332junk", "26 A428", "26A42/8", "25G332\0extra",
                      "26A" + String(repeating: "1", count: 61)])
    func rejectsUnqualifiedOrMalformedBuilds(_ build: String) {
        build.withCString { pointer in
            #expect(NPAXWindowNumberABIAllowsBuild(pointer, build.utf8.count + 1) == 0)
        }
    }

    @Test func rejectsAbsentTruncatedOrOversizedKernelResponses() {
        #expect(NPAXWindowNumberABIAllowsBuild(nil, 7) == 0)
        "25G332".withCString { pointer in
            #expect(NPAXWindowNumberABIAllowsBuild(pointer, 0) == 0)
            #expect(NPAXWindowNumberABIAllowsBuild(pointer, 6) == 0)
            // Oversized lengths must be rejected before inspecting the buffer.
            #expect(NPAXWindowNumberABIAllowsBuild(pointer, 65) == 0)
        }
        let unterminated: [CChar] = [50, 53, 71, 51, 51, 50, 120]
        unterminated.withUnsafeBufferPointer { buffer in
            #expect(NPAXWindowNumberABIAllowsBuild(buffer.baseAddress, buffer.count) == 0)
        }
    }
}
