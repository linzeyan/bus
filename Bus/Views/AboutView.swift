import SwiftUI

struct AboutView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("資料來源") {
                    // Attribution is a licence condition for all three sources (政府資料開放授權條款).
                    Text("路線與站牌：交通部運輸資料流通服務平臺（TDX）")
                    Text("即時到站：臺北市政府公共運輸處、新北市政府、交通部公路局（公路客運）")
                    if let v = model.packVersion { LabeledContent("路線資料日期", value: v) }
                }
                Section("推估方式") {
                    Text("乘車時間依站間距離推估，尖峰時段可能較久。沒有即時資料時，等車時間以推估顯示並標示清楚。")
                }
                Section("隱私") {
                    Text("位置只在 App 內用來找附近站牌，不會傳出；不需帳號，也不收集任何資料。")
                }
            }
            .navigationTitle("關於")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
