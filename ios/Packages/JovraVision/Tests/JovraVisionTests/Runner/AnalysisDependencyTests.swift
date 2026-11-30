import Foundation
import JovraVision
import Testing

struct AnalysisDependencyTests {
    @Test(arguments: [false, true])
    func changedInputInvalidatesDependentOutputsAndState(interrupted: Bool) async throws {
        let reader = SyntheticReader(segments: [.init(startMs: 0, durationMs: 1000)], fps: 10, luma: { _ in 0 })
        let folder = Workspace.make()
        defer { try? FileManager.default.removeItem(at: folder) }
        let oldInput = ConstantStage(version: "1", value: 10)
        let original = AnalysisRunner(stages: [oldInput, CumulativeStage(input: oldInput)], reader: reader, workspace: folder)
        if interrupted {
            await #expect(throws: SimulatedKill.self) {
                try await original.run { progress in
                    if progress >= 0.75 { throw SimulatedKill() }
                }
            }
        } else {
            _ = try await original.run()
        }
        let newInput = ConstantStage(version: "2", value: 20)
        let result = try await AnalysisRunner(stages: [newInput, CumulativeStage(input: newInput)],
                                               reader: reader, workspace: folder).run()
        let output = try JSONDecoder().decode(AnalysisStageOutput<Int>.self,
                                              from: #require(result.outputs[CumulativeStage.stageID]))
        #expect(output.observations == [20, 40])
        #expect(result.resumes.isEmpty, "state from the previous input must not resume")
    }
}

private struct ConstantStage: AnalysisStage {
    static let stageID: AnalysisStageID = "fixture.constant"
    var id: AnalysisStageID { Self.stageID }
    let version: String
    let value: Int
    var inputs: [AnalysisStageID] { [] }
    var windowMs: Int { 500 }

    func analyse(_ window: AnalysisWindow, media: any AnalysisWindowReader, prior: AnalysisPriorOutputs,
                 state: inout AnalysisNoState) async throws -> AnalysisWindowResult<Int> {
        .analysed([value])
    }
}

private struct CumulativeStage: AnalysisStage {
    struct State: Codable, Equatable, Sendable { var total = 0 }
    static let stageID: AnalysisStageID = "fixture.cumulative"
    var id: AnalysisStageID { Self.stageID }
    var version: String { "1" }
    let input: ConstantStage
    var inputs: [AnalysisStageID] { [input.id] }
    var windowMs: Int { 500 }
    func initialState() -> State { State() }

    func analyse(_ window: AnalysisWindow, media: any AnalysisWindowReader, prior: AnalysisPriorOutputs,
                 state: inout State) async throws -> AnalysisWindowResult<Int> {
        state.total += try prior.output(of: input).observations[window.index]
        return .analysed([state.total])
    }
}
