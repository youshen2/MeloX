import SwiftUI

struct SmartPlaylistEditor: View {
    @Environment(\.dismiss) private var dismiss
    @SwiftUI.State var draft: LocalSmartPlaylist
    let onSave: (LocalSmartPlaylist) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("智能播放列表").font(.title2.bold())
            TextField("名称", text: $draft.name)
            Picker("规则", selection: $draft.match) {
                Text("满足所有条件").tag(LocalSmartPlaylist.Match.all)
                Text("满足任一条件").tag(LocalSmartPlaylist.Match.any)
            }.pickerStyle(.segmented)
            ScrollView {
                VStack(spacing: 12) {
                    ForEach($draft.rules) { $rule in
                        HStack {
                            Picker("字段", selection: $rule.field) {
                                ForEach(SmartPlaylistRule.Field.allCases, id: \.self) { Text($0.label).tag($0) }
                            }.frame(width: 125)
                                .onChange(of: rule.field) { rule.operation = SmartPlaylistRule.operations(for: rule.field)[0] }
                            Picker("比较", selection: $rule.operation) {
                                ForEach(SmartPlaylistRule.operations(for: rule.field), id: \.self) { Text($0.label).tag($0) }
                            }.frame(width: 155)
                            if rule.operation != .unknown {
                                if rule.field == .genre || rule.field == .format {
                                    TextField("内容", text: $rule.text)
                                } else {
                                    TextField("数值", value: $rule.number, format: .number).frame(width: 75)
                                    if rule.operation == .between {
                                        Text("至")
                                        TextField("上限", value: $rule.upperBound, format: .number).frame(width: 75)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                            Button { draft.rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "minus.circle") }
                                .disabled(draft.rules.count == 1)
                        }.labelsHidden()
                    }
                }
            }.frame(minHeight: 120, maxHeight: 270)
            Button("添加条件", systemImage: "plus") { draft.rules.append(SmartPlaylistRule()) }
            Text("结果随曲库变化更新。最近天数按连续 24 小时计算；从未播放须使用单独条件。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { draft.modifiedAt = Date(); onSave(draft); dismiss() }
                    .disabled(!draft.isValid).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 650)
    }
}
