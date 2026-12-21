// swiftpreview:dep Sources/Routes/Routes.swift
import SwiftUI

struct LiveRoutes: View {
    @WorkbenchValue("handoff") var handoff = Handoff.fixture()
    @Knob("Padding", range: 0...48) var inset = 8.0
    @Knob("Show border") var border = true
    var body: some View {
        Routes(state: handoff).padding(inset)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.secondary.opacity(border ? 0.35 : 0)))
    }
}

#Preview("Handoff") { LiveRoutes() }
