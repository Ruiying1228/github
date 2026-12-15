import SwiftUI
import WebKit

/// An in-app web view with an explicit, user-initiated snapshot action.
/// WKWebView snapshots only this app's rendered web content; it cannot capture
/// another app's screen or the device-wide display.
struct InAppScreenshotBrowser: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = "https://www.baidu.com"
    @State private var webView: WKWebView?
    @State private var pageLoaded = false
    @State private var isCapturing = false
    @State private var errorMessage: String?
    let onCapture: (UIImage) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                    TextField("输入网页地址", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(loadAddress)
                    Button("前往", action: loadAddress)
                        .font(.subheadline.weight(.semibold))
                        .disabled(isCapturing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(uiColor: .secondarySystemGroupedBackground))

                BrowserWebView(address: $address, webView: $webView, pageLoaded: $pageLoaded)
                    .background(Color(uiColor: .systemBackground))

                VStack(spacing: 8) {
                    if let errorMessage {
                        Text(errorMessage).font(.footnote).foregroundStyle(.red)
                    }
                    Button(action: capturePage) {
                        HStack(spacing: 10) {
                            if isCapturing { ProgressView().tint(.white) }
                            Image(systemName: "camera.viewfinder")
                            Text(isCapturing ? "正在截取页面…" : "截图并识别日程")
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(pageLoaded && !isCapturing ? Color.green : Color.gray,
                                    in: RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(!pageLoaded || isCapturing)
                    Text("只截取上方网页区域。浏览器按钮和地址栏不会进入截图。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(14)
                .background(.bar)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("打开内容并截图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func loadAddress() {
        var value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            errorMessage = "请输入网页地址。"
            return
        }
        if !value.contains("://") { value = "https://" + value }
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil else {
            errorMessage = "网页地址无效，请检查后重试。"
            return
        }
        address = url.absoluteString
        errorMessage = nil
        pageLoaded = false
        if let webView { webView.load(URLRequest(url: url)) }
    }

    private func capturePage() {
        guard let webView else { return }
        isCapturing = true
        errorMessage = nil
        webView.takeSnapshot(with: nil) { image, error in
            Task { @MainActor in
                isCapturing = false
                guard let image else {
                    errorMessage = error == nil ? "无法截取当前网页，请稍后重试。" : "网页截图失败，请重新加载页面后重试。"
                    return
                }
                onCapture(image)
            }
        }
    }
}

private struct BrowserWebView: UIViewRepresentable {
    @Binding var address: String
    @Binding var webView: WKWebView?
    @Binding var pageLoaded: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(pageLoaded: $pageLoaded)
    }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero)
        view.navigationDelegate = context.coordinator
        webView = view
        if let url = URL(string: address) { view.load(URLRequest(url: url)) }
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private var pageLoaded: Binding<Bool>

        init(pageLoaded: Binding<Bool>) { self.pageLoaded = pageLoaded }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            pageLoaded.wrappedValue = true
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            pageLoaded.wrappedValue = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            pageLoaded.wrappedValue = false
        }
    }
}
