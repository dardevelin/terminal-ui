import Testing
@testable import TerminalUI

@Suite("OnChange overloads and initial observation")
@MainActor
struct OnChangeTests {
    private struct Change: Equatable {
        let oldValue: Int
        let newValue: Int
    }

    private final class Observations {
        var changes: [Change] = []
        var values: [Int] = []

        func record(_ oldValue: Int, _ newValue: Int) {
            changes.append(Change(oldValue: oldValue, newValue: newValue))
        }
    }

    private func verify(
        initial: Bool = false,
        receivesOldValue: Bool = true,
        makeView: (Int, Observations) -> ModifiedView<Text, OnChangeModifier<Int>>
    ) {
        let graph = AttributeGraph()
        let observations = Observations()
        let initialChanges = initial ? [Change(oldValue: 3, newValue: 3)] : []
        let changes = [Change(oldValue: 3, newValue: 7), Change(oldValue: 7, newValue: 9)]
        let initialValues = initial ? [3] : []

        for (value, changeCount) in [(3, 0), (3, 0), (7, 1), (7, 1), (9, 2), (9, 2)] {
            let expectedChanges = initialChanges + changes.prefix(changeCount)
            let expectedValues = initialValues + [7, 9].prefix(changeCount)
            graph.update(from: makeView(value, observations))
            if receivesOldValue {
                #expect(observations.changes == expectedChanges)
            } else {
                #expect(observations.values == expectedValues)
            }
        }
    }

    @Test func twoArgumentTrailingClosureDefaultsToNoInitialCall() {
        verify { value, observations in
            Text("value \(value)").onChange(of: value) { oldValue, newValue in
                observations.record(oldValue, newValue)
            }
        }
    }

    @Test(arguments: [false, true])
    func twoArgumentInitialOption(initial: Bool) {
        verify(initial: initial) { value, observations in
            Text("value \(value)").onChange(of: value, initial: initial) { oldValue, newValue in
                observations.record(oldValue, newValue)
            }
        }
    }

    @Test func existingTwoArgumentPerformLabel() {
        verify { value, observations in
            Text("value \(value)").onChange(of: value, perform: { oldValue, newValue in
                observations.record(oldValue, newValue)
            })
        }
    }

    @Test func zeroArgumentTrailingClosureDefaultsToNoInitialCall() {
        verify(receivesOldValue: false) { value, observations in
            Text("value \(value)").onChange(of: value) {
                observations.values.append(value)
            }
        }
    }

    @Test(arguments: [false, true])
    func zeroArgumentInitialOption(initial: Bool) {
        verify(initial: initial, receivesOldValue: false) { value, observations in
            Text("value \(value)").onChange(of: value, initial: initial) {
                observations.values.append(value)
            }
        }
    }

    @Test func optionalNilIsAnInitialValue() {
        let graph = AttributeGraph()
        var oldValues: [Int?] = []
        var newValues: [Int?] = []

        for value: Int? in [nil, nil, 7, 7, nil, nil] {
            graph.update(from: Text("optional").onChange(of: value, initial: true) { oldValue, newValue in
                oldValues.append(oldValue)
                newValues.append(newValue)
            })
        }
        #expect(oldValues == [nil, nil, 7])
        #expect(newValues == [nil, 7, nil])
    }

    @Test func oneArgumentTrailingClosure() {
        verify(receivesOldValue: false) { value, observations in
            Text("value \(value)").onChange(of: value) { newValue in
                observations.values.append(newValue)
            }
        }
    }

    @Test func oneArgumentPerformLabel() {
        verify(receivesOldValue: false) { value, observations in
            Text("value \(value)").onChange(of: value, perform: { newValue in
                observations.values.append(newValue)
            })
        }
    }
}
