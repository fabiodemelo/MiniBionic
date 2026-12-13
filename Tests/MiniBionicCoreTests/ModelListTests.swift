import Foundation
import Testing
@testable import MiniBionicCore

@Suite("Model lists from lms JSON")
struct ModelListTests {
    let psJSON = """
    [{"type":"llm","modelKey":"thinkingmachines/inkling-2-mini","displayName":"Inkling 2 Mini",
      "sizeBytes":17292418928,"identifier":"thinkingmachines/inkling-2-mini","contextLength":131072,
      "status":"generating","queued":1,"engine":"omlx","quantization":{"name":"NVFP4","bits":4}},
     {"type":"embedding","modelKey":"nomic","displayName":"Nomic Embed","sizeBytes":84106624,
      "identifier":"nomic","status":"idle"}]
    """

    @Test("parses loaded models and their status")
    func parsesLoaded() throws {
        let models = try ModelList.decodeLoaded(psJSON)
        #expect(models.count == 2)
        #expect(models[0].displayName == "Inkling 2 Mini")
        #expect(models[0].activity == .generating)
        #expect(models[0].quantizationName == "NVFP4")
        #expect(models[0].contextLength == 131_072)
        #expect(models[1].activity == .idle)
    }

    @Test("ignores text printed before the JSON")
    func toleratesNoise() throws {
        let models = try ModelList.decodeLoaded("Waking up the server...\n" + psJSON)
        #expect(models.count == 2)
    }

    @Test("unknown status becomes .other, not a failure")
    func unknownStatus() throws {
        let json = #"[{"modelKey":"a","displayName":"A","identifier":"a","status":"warming"}]"#
        #expect(try ModelList.decodeLoaded(json)[0].activity == .other("warming"))
    }

    @Test("parses models on disk and hides embedding models")
    func parsesDisk() throws {
        let json = """
        [{"type":"llm","modelKey":"q","displayName":"Qwen4 35B","sizeBytes":35221026481,"paramsString":"35B"},
         {"type":"embedding","modelKey":"e","displayName":"Embed","sizeBytes":1}]
        """
        let models = try ModelList.decodeDisk(json)
        #expect(models.map(\.modelKey) == ["q"])
        #expect(models[0].paramsString == "35B")
    }

    @Test("throws a readable error when there is no JSON")
    func noJSON() {
        #expect(throws: ModelList.DecodeError.noJSON) { try ModelList.decodeLoaded("error: not running") }
    }
}
