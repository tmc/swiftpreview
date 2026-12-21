// swiftpreview:dep Sources/Routes/Routes.swift
import SwiftUI

#Preview("Handoff") { Routes(state: .fixture()) }
#Preview("Same tab") {
    var state = Handoff.fixture()
    state.moved = false
    return Routes(state: state)
}
