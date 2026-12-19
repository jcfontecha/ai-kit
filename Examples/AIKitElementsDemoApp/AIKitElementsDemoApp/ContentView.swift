//
//  ContentView.swift
//  AIKitElementsDemoApp
//
//  Created by Juan Carlos on 12/26/25.
//

import SwiftUI
@_spi(Prototype) import AIKitElements

struct ContentView: View {
    @AppStorage(AppSettings.attachmentsShowThroughGlassKey) private var attachmentsShowThroughGlass = false
    @State private var query: String = ""
    /// Settable at launch to open on one demo: `-DemoSelection demo/side-pane`.
    @State private var selection: ComponentID? = UserDefaults.standard.string(forKey: "DemoSelection")

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Demos") {
                    NavigationLink(value: "demo/coding-assistant") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Coding Assistant")
                            Text("Compact work-log tool grouping, syntax-highlighted code blocks, and diagnostics tables")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink(value: "demo/side-pane") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Side Pane")
                            Text("A coding agent's chat in a narrow, dark pane beside a viewer")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink(value: "demo/chat") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Chat Demo")
                            Text("Live OpenRouter chat using the current component set")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink(value: "demo/chat-bottom-bar") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Chat Demo (Bottom Bar)")
                            Text("Chat composer with expanded bottom buttons")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink(value: "demo/fresh-chat") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Fresh Chat Demo")
                            Text("Live OpenRouter chat (no initial messages)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink(value: "demo/long-chat") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Long Chat Demo")
                            Text("Long conversation with tool calls + images")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink(value: "demo/chat-sheet") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Chat Sheet Demo")
                            Text("Chat embedded in a resizable sheet")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink(value: "settings/openrouter") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Settings")
                            Text("Configure OpenRouter API key + model")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                ForEach(ComponentCategory.allCases) { category in
                    let components = ComponentCatalog.components(in: category, matching: query)
                    if components.isEmpty {
                        EmptyView()
                    } else {
                        Section(category.title) {
                            ForEach(components) { component in
                                NavigationLink(value: component.id) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(component.name)
                                        Text(component.summary)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("AIKit Elements")
            .searchable(text: $query, placement: .sidebar, prompt: "Search components")
        } detail: {
            Group {
                if selection == "demo/coding-assistant" {
                    #if os(iOS)
                    CodingAssistantDemoView()
                        .navigationTitle("Coding Assistant")
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                    CodingAssistantDemoView()
                        .navigationTitle("Coding Assistant")
                    #endif
                } else if selection == "demo/side-pane" {
                    SidePaneChatDemoView()
                        .navigationTitle("Side Pane")
                } else if selection == "demo/chat" {
                    #if os(iOS)
                    SimpleChatDemoView()
                        .navigationTitle("Chat Demo")
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                    SimpleChatDemoView()
                        .navigationTitle("Chat Demo")
                    #endif
                } else if selection == "demo/chat-bottom-bar" {
                    #if os(iOS)
                    BottomBarChatDemoView()
                        .navigationTitle("Chat Demo (Bottom Bar)")
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                    BottomBarChatDemoView()
                        .navigationTitle("Chat Demo (Bottom Bar)")
                    #endif
                } else if selection == "demo/fresh-chat" {
                    #if os(iOS)
                    FreshChatDemoView()
                        .navigationTitle("Fresh Chat Demo")
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                    FreshChatDemoView()
                        .navigationTitle("Fresh Chat Demo")
                    #endif
                } else if selection == "demo/long-chat" {
                    #if os(iOS)
                    LongChatWithImagesDemoView()
                        .navigationTitle("Long Chat Demo")
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                    LongChatWithImagesDemoView()
                        .navigationTitle("Long Chat Demo")
                    #endif
                } else if selection == "demo/chat-sheet" {
                    #if os(iOS)
                    ChatSheetDemoView()
                        .navigationTitle("Chat Sheet Demo")
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                    ChatSheetDemoView()
                        .navigationTitle("Chat Sheet Demo")
                    #endif
                } else if selection == "settings/openrouter" {
                    #if os(iOS)
                    OpenRouterSettingsView()
                        .navigationTitle("Settings")
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                    OpenRouterSettingsView()
                        .navigationTitle("Settings")
                    #endif
                } else if let selection, let component = ComponentCatalog.component(id: selection) {
                    #if os(iOS)
                    ComponentDetailView(component: component)
                        .navigationTitle(component.name)
                        .navigationBarTitleDisplayMode(.inline)
                    #else
                    ComponentDetailView(component: component)
                        .navigationTitle(component.name)
                    #endif
                } else {
                    ContentUnavailableView("Select a component", systemImage: "square.grid.2x2")
                }
            }
            .promptInputAttachmentsShowThroughGlass(attachmentsShowThroughGlass)
            .toolbar {
                if selection?.hasPrefix("demo/") == true {
                    ToolbarItem(placement: .primaryAction) {
                        // Prototype: compare the two before one of them goes.
                        Menu {
                            Picker("Attachments behind the composer", selection: $attachmentsShowThroughGlass) {
                                Text("Cut off").tag(false)
                                Text("Show through the glass").tag(true)
                            }
                        } label: {
                            Image(systemName: "square.on.square")
                        }
                    }
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        ContentView()
    }
}
