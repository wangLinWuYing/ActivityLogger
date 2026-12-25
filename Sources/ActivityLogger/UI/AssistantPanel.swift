import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AssistantPanel: View {
  let report: Report
  let empty: Bool
  @State private var question = "总结这段时间的活动，生成一份工作简报。"
  @State private var answer = ""
  @State private var task: Task<Void, Never>?
  @State private var failed = false
  @State private var copied = false
  @State private var exportError: String?
  @State private var selected: QuickQuestion = .app

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        if !empty {
          Label("常用问题", systemImage: "questionmark.bubble").font(.title2.bold())
          Picker("选择问题", selection: $selected) {
            ForEach(QuickQuestion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.labelsHidden().frame(maxWidth: 300)
          Text(selected.answer(report)).textSelection(.enabled)
          Divider()
        }
        HStack {
          Label("活动摘要", systemImage: "chart.bar.doc.horizontal").font(.title2.bold())
          Spacer()
          Button(copied ? "已复制" : "复制 Markdown") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report.markdown, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
          }
          .disabled(empty)
          Button("导出 Markdown") { exportMarkdown() }
            .disabled(empty)
        }
        Text("下方由本地统计直接生成。当前周期可能尚未结束，无记录的时段无法推断。")
          .foregroundStyle(.secondary)
        Text(report.facts)
          .textSelection(.enabled).lineSpacing(3)
          .frame(maxWidth: .infinity, alignment: .leading).padding(18)
          .background(Color.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        Divider()
        Label("问本机模型", systemImage: "sparkles").font(.title2.bold())
        if empty {
          Text("所选范围暂无活动，请先选择有记录的日期。").foregroundStyle(.secondary)
        } else if Report.available {
          Text("仅在点击生成后，将上方摘要和问题交给本机模型。不会传入备注正文。")
            .foregroundStyle(.secondary)
          HStack(spacing: 8) {
            ForEach(
              [
                ("周会总结", "用 3 句话总结这段时间的工作节奏、分类分布和峰值时段。"),
                ("切换分析", "分析应用切换和专注块情况，客观指出最容易被打断的时段。"),
                ("下周建议", "基于当前统计与上期对比，给两条简短可执行的节奏调整建议。"),
              ], id: \.0
            ) { label, prompt in
              Button(label) { question = prompt }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
          }
          HStack {
            TextField("输入问题", text: $question, axis: .vertical)
              .textFieldStyle(.roundedBorder).lineLimit(1...4)
            if task != nil {
              ProgressView().controlSize(.small)
              Button("停止") {
                task?.cancel()
                task = nil
              }
            } else {
              Button("生成") { generate() }.buttonStyle(.borderedProminent)
                .disabled(
                  question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || question.count > 400)
            }
          }
          if failed { Text("模型未能完成回答。请查看上方统计或稍后重试。").foregroundStyle(.orange) }
          if !answer.isEmpty {
            Text("AI 生成，请核对数据").font(.caption).foregroundStyle(.secondary)
            Text(answer).textSelection(.enabled).lineSpacing(4)
          }
        } else {
          Text("当前无法使用本机模型。需要 macOS 26 或更新版本，且 Apple Intelligence 本机模型已就绪。常用问题和摘要直接根据本机数据计算。")
            .foregroundStyle(.secondary)
        }
      }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
    .onDisappear {
      task?.cancel()
      task = nil
    }
    .alert(
      "导出失败", isPresented: Binding(get: { exportError != nil }, set: { _ in exportError = nil })
    ) {
      Button("好") { exportError = nil }
    } message: {
      Text(exportError ?? "")
    }
  }

  private func exportMarkdown() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
    panel.nameFieldStringValue = "活动报告-\(report.period.start.dayKey).md"
    panel.message = "导出 Markdown 聚合报告（不含备注正文）。"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try report.markdown.write(to: url, atomically: true, encoding: .utf8)
    } catch {
      exportError = error.localizedDescription
    }
  }

  private func generate() {
    let prompt = question
    answer = ""
    failed = false
    task = Task { @MainActor in
      do {
        let response = try await report.ask(prompt)
        guard !Task.isCancelled else { return }
        answer = response
      } catch {
        guard !Task.isCancelled else { return }
        failed = true
      }
      task = nil
    }
  }
}
