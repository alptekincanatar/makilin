import MakilinCore
import SwiftUI

/// Yalnızca ilk açılışta görünür. Tek düğme, tek karar.
struct WelcomeView: View {
    @ObservedObject var model: CleanModel

    var body: some View {
        IntroColumn(
            title: "Mac'inde yer aç", text: "Programların biriktirdiği geçici dosyaları bul, gereksizleri sil.", showsIcon: true,
            facts: [
                ("Ne silinir", "Programların geçici dosyaları. Sen onaylamadan hiçbir şey silinmez."),
                ("Ne kalır", "Fotoğrafların, belgelerin ve çalışmaların kendiliğinden silinmez."),
                ("İzin", "Mac, Finder için izin sorarsa “İzin Ver”e (eski Mac'lerde “Tamam”a) bas. Çöp\u{00A0}Sepeti'ni boşaltmak için gerekiyor."),
            ],
            action: { model.finishWelcome() }
        ) {
            DiskOverview(disk: model.disk).padding(.bottom, 28)
        }
    }
}
