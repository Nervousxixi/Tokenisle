import Foundation

/// Lookup table and dynamic pattern translator for Japanese, French, Spanish, and Korean.
/// English keys are matched verbatim against `L10n.t(_:_:language:)` call sites.
public enum L10nCatalog {
    public struct Translations: Sendable {
        public let ja: String
        public let fr: String
        public let es: String
        public let ko: String

        public init(ja: String, fr: String, es: String, ko: String) {
            self.ja = ja
            self.fr = fr
            self.es = es
            self.ko = ko
        }

        public func text(for language: ResolvedLanguage) -> String? {
            switch language {
            case .japanese: return ja
            case .french: return fr
            case .spanish: return es
            case .korean: return ko
            case .zhHans, .zhHant, .english: return nil
            }
        }
    }

    public static func translate(_ english: String, to language: ResolvedLanguage) -> String? {
        if let exact = entries[english]?.text(for: language) {
            return exact
        }
        return translatePattern(english, to: language)
    }

    private static func translatePattern(_ en: String, to lang: ResolvedLanguage) -> String? {
        if en.hasPrefix("Update available: v") {
            let v = String(en.dropFirst("Update available: v".count))
            return Translations(
                ja: "新しいバージョン v\(v) があります",
                fr: "Mise à jour disponible : v\(v)",
                es: "Actualización disponible: v\(v)",
                ko: "새 버전 v\(v) 사용 가능"
            ).text(for: lang)
        }
        if en.hasPrefix("Resets in ") {
            let d = String(en.dropFirst("Resets in ".count))
            return Translations(
                ja: "\(d)後にリセット",
                fr: "Réinit. dans \(d)",
                es: "Reinicio en \(d)",
                ko: "\(d) 후 초기화"
            ).text(for: lang)
        }
        if en.hasPrefix("resets in ") {
            let d = String(en.dropFirst("resets in ".count))
            return Translations(
                ja: "\(d)後にリセット",
                fr: "réinit. dans \(d)",
                es: "reinicio en \(d)",
                ko: "\(d) 후 초기화"
            ).text(for: lang)
        }
        if en.hasPrefix("Banked resets ×") {
            let c = String(en.dropFirst("Banked resets ×".count))
            return Translations(
                ja: "予備リセット ×\(c)",
                fr: "Réinit. en réserve ×\(c)",
                es: "Reinicios extra ×\(c)",
                ko: "보유 초기화 ×\(c)"
            ).text(for: lang)
        }
        if en.hasPrefix("Delete tag ") {
            let name = String(en.dropFirst("Delete tag ".count))
            return Translations(
                ja: "タグ「\(name)」を削除",
                fr: "Supprimer l’étiquette \(name)",
                es: "Eliminar etiqueta \(name)",
                ko: "태그 \(name) 삭제"
            ).text(for: lang)
        }
        if en.hasPrefix("Rename tag ") {
            let name = String(en.dropFirst("Rename tag ".count))
            return Translations(
                ja: "タグ「\(name)」の名前を変更",
                fr: "Renommer l’étiquette \(name)",
                es: "Renombrar etiqueta \(name)",
                ko: "태그 \(name) 이름 변경"
            ).text(for: lang)
        }
        if en.hasPrefix("Enable ") && en != "Enable Global Shortcuts" && en != "Enable Study Timer in General first." && en != "Enable Study Timer, Tokenisle, and Completion Card first." {
            let name = String(en.dropFirst("Enable ".count))
            return Translations(
                ja: "\(name) を有効化",
                fr: "Activer \(name)",
                es: "Activar \(name)",
                ko: "\(name) 활성화"
            ).text(for: lang)
        }
        if en.hasPrefix("Error: ") {
            let msg = String(en.dropFirst("Error: ".count))
            return Translations(
                ja: "エラー: \(msg)",
                fr: "Erreur : \(msg)",
                es: "Error: \(msg)",
                ko: "오류: \(msg)"
            ).text(for: lang)
        }
        if en.hasPrefix("Hex color ") {
            let hex = String(en.dropFirst("Hex color ".count))
            return Translations(
                ja: "16進カラー \(hex)",
                fr: "Couleur hex \(hex)",
                es: "Color hex \(hex)",
                ko: "16진수 색상 \(hex)"
            ).text(for: lang)
        }
        if en.hasPrefix("Preview ") && en != "Preview on Tokenisle" && en != "Preview on Island" {
            let title = String(en.dropFirst("Preview ".count))
            return Translations(
                ja: "「\(title)」をプレビュー",
                fr: "Aperçu : \(title)",
                es: "Vista previa: \(title)",
                ko: "\(title) 미리보기"
            ).text(for: lang)
        }
        if en.hasPrefix("Start ") && en != "Start / Pause" && en != "Start or pause from the dashboard" {
            let next = String(en.dropFirst("Start ".count))
            return Translations(
                ja: "\(next)を開始",
                fr: "Démarrer : \(next)",
                es: "Iniciar \(next)",
                ko: "\(next) 시작"
            ).text(for: lang)
        }
        if en.hasPrefix("Focus session complete (") && en.hasSuffix("). Time for a break.") {
            let tag = String(en.dropFirst("Focus session complete (".count).dropLast("). Time for a break.".count))
            return Translations(
                ja: "集中セッション完了（\(tag)）。少し休憩しましょう。",
                fr: "Session de concentration terminée (\(tag)). Place à la pause.",
                es: "Sesión de concentración completada (\(tag)). Toca descansar.",
                ko: "집중 세션 완료(\(tag)). 잠시 휴식하세요."
            ).text(for: lang)
        }
        if en.hasSuffix(" min"), let n = Int(en.dropLast(" min".count)) {
            return Translations(ja: "\(n) 分", fr: "\(n) min", es: "\(n) min", ko: "\(n)분").text(for: lang)
        }
        if en.hasSuffix(" sec"), let n = Int(en.dropLast(" sec".count)) {
            return Translations(ja: "\(n) 秒", fr: "\(n) s", es: "\(n) s", ko: "\(n)초").text(for: lang)
        }
        if en.hasSuffix("% left"), let whole = Int(en.dropLast("% left".count)) {
            return Translations(ja: "残り \(whole)%", fr: "\(whole)% restant", es: "\(whole)% restante", ko: "\(whole)% 남음").text(for: lang)
        }
        if en.hasSuffix("% used"), let whole = Int(en.dropLast("% used".count)) {
            return Translations(ja: "\(whole)% 使用", fr: "\(whole)% utilisé", es: "\(whole)% usado", ko: "\(whole)% 사용").text(for: lang)
        }
        if en.hasSuffix("m ago"), let m = Int(en.dropLast("m ago".count)) {
            return Translations(ja: "\(m)分前", fr: "il y a \(m) min", es: "hace \(m) min", ko: "\(m)분 전").text(for: lang)
        }
        if en.hasSuffix("s ago"), let s = Int(en.dropLast("s ago".count)) {
            return Translations(ja: "\(s)秒前", fr: "il y a \(s) s", es: "hace \(s) s", ko: "\(s)초 전").text(for: lang)
        }
        return nil
    }

    /// Every exact-match translation. The Grok Bot strings are added only in builds with the
    /// optional `TOKENISLE_GROKBOT` flag, so a default build's binary carries no Grok Bot text.
    public static let entries: [String: Translations] = {
        #if TOKENISLE_GROKBOT
        return baseEntries.merging(grokBotEntries) { base, _ in base }
        #else
        return baseEntries
        #endif
    }()

    #if TOKENISLE_GROKBOT
    private static let grokBotEntries: [String: Translations] = [
        "Authorize Grok Bot": Translations(ja: "Grok Bot を認証", fr: "Autoriser Grok Bot", es: "Autorizar Grok Bot", ko: "Grok Bot 인증"),
        "• Grok Bot: Signs in via browser PKCE OAuth and stores tokens in Keychain.": Translations(ja: "• Grok Bot: ブラウザの PKCE OAuth でサインインし、トークンをキーチェーンに保存します。", fr: "• Grok Bot : connexion OAuth PKCE dans le navigateur, jetons dans le Trousseau.", es: "• Grok Bot: inicia sesión mediante OAuth PKCE y guarda tokens en el Llavero.", ko: "• Grok Bot: 브라우저 PKCE OAuth로 로그인하고 키체인에 토큰을 저장합니다."),
    ]
    #endif

    private static let baseEntries: [String: Translations] = [
        " · ": Translations(ja: " · ", fr: " · ", es: " · ", ko: " · "),
        "7 Days": Translations(ja: "7日間", fr: "7 jours", es: "7 días", ko: "7일"),
        "=== Tokenisle: Starting Antigravity (agy) Sign-In ===": Translations(ja: "=== Tokenisle: Antigravity (agy) サインインを開始 ===", fr: "=== Tokenisle : Connexion à Antigravity (agy) ===", es: "=== Tokenisle: Iniciando sesión en Antigravity (agy) ===", ko: "=== Tokenisle: Antigravity (agy) 로그인 시작 ==="),
        "A black pill around the camera at the top of your screen. Click it to open a compact card.": Translations(ja: "画面上部のカメラ周囲の黒いピル。クリックでコンパクトカードを開きます。", fr: "Une pilule noire autour de la caméra en haut de l’écran. Cliquez pour ouvrir une mini-carte.", es: "Una píldora negra junto a la cámara superior. Haz clic para abrir una tarjeta compacta.", ko: "화면 상단 카메라 주변의 검은색 알약 모양 바입니다. 클릭하면 요약 카드가 열립니다."),
        "A gently pulsing blue strip on the screen edge. Hover over it to slide out the dashboard.": Translations(ja: "画面端で穏やかに点滅する青いバー。カーソルを合わせるとパネルが開きます。", fr: "Une barre bleue discrète au bord de l’écran. Survolez-la pour afficher le panneau.", es: "Una barra azul pulsante en el borde. Pasa el cursor para desplegar el panel.", ko: "화면 가장자리에서 은은하게 맥박치는 파란 바입니다. 마우스를 올리면 패널이 열립니다."),
        "AC Power": Translations(ja: "電源接続", fr: "Secteur", es: "Corriente CA", ko: "전원 어댑터"),
        "AI Usage": Translations(ja: "AI使用量", fr: "Usage IA", es: "Uso de IA", ko: "AI 사용량"),
        "AI Usage Monitor": Translations(ja: "AI使用量モニター", fr: "Suivi d’usage IA", es: "Monitor de uso IA", ko: "AI 사용량 모니터"),
        "AI usage dock (hidden)": Translations(ja: "AI使用量ドック（非表示）", fr: "Dock d’usage IA (masqué)", es: "Dock de uso de IA (oculto)", ko: "AI 사용량 독(숨김)"),
        "AI Usage Monitor is off": Translations(ja: "AI使用量モニターはオフです", fr: "Le suivi IA est désactivé", es: "El monitor de IA está desactivado", ko: "AI 사용량 모니터가 꺼져 있습니다"),
        "AI Usage Monitor is off. Turn it on to check platform usage.": Translations(ja: "AI使用量モニターはオフです。各プラットフォームの枠を確認するにはオンにしてください。", fr: "Le suivi IA est désactivé. Activez-le pour consulter vos quotas.", es: "El monitor de IA está desactivado. Actívalo para ver las cuotas.", ko: "AI 사용량 모니터가 꺼져 있습니다. 플랫폼 할당량을 확인하려면 켜세요."),
        "AI Usage Only": Translations(ja: "AI使用量のみ", fr: "Usage IA seul", es: "Solo uso de IA", ko: "AI 사용량만"),
        "AI Usage · Left": Translations(ja: "AI使用量 · 残り", fr: "Usage IA · Restant", es: "Uso de IA · Restante", ko: "AI 사용량 · 남음"),
        "Accent": Translations(ja: "アクセント", fr: "Accent", es: "Acento", ko: "강조색"),
        "Active: Eco (2.5s media poll)": Translations(ja: "現在: 省電力（メディア確認 2.5秒）", fr: "Actif : Éco (sondage 2,5 s)", es: "Activo: Eco (sondeo 2,5 s)", ko: "현재: 절전 모드(미디어 2.5초)"),
        "Active: Performance (1s media poll)": Translations(ja: "現在: 高パフォーマンス（メディア確認 1秒）", fr: "Actif : Performances (sondage 1 s)", es: "Activo: Rendimiento (sondeo 1 s)", ko: "현재: 고성능(미디어 1초)"),
        "Add": Translations(ja: "追加", fr: "Ajouter", es: "Añadir", ko: "추가"),
        "Alert Thresholds": Translations(ja: "警告しきい値", fr: "Seuils d’alerte", es: "Umbrales de alerta", ko: "경고 임계값"),
        "All": Translations(ja: "すべて", fr: "Tout", es: "Todo", ko: "전체"),
        "Allow Tokenisle in System Settings › General › Login Items.": Translations(ja: "システム設定 › 一般 › ログイン項目 で Tokenisle を許可してください。", fr: "Autorisez Tokenisle dans Réglages Système › Général › Ouverture.", es: "Permite Tokenisle en Ajustes del Sistema › General › Ítems de inicio.", ko: "시스템 설정 › 일반 › 로그인 항목에서 Tokenisle를 허용하세요."),
        "Always Center Island": Translations(ja: "常に中央のメインアイランド", fr: "Toujours au centre", es: "Siempre isla central", ko: "항상 중앙 메인 아일랜드"),
        "Always Left Compact Pill": Translations(ja: "常に左側のコンパクトピル", fr: "Toujours à gauche (compact)", es: "Siempre píldora izquierda", ko: "항상 왼쪽 미니 캡슐"),
        "Always Right Side Bubble": Translations(ja: "常に右側の丸いサブバブル", fr: "Toujours bulle à droite", es: "Siempre burbuja derecha", ko: "항상 오른쪽 원형 버블"),
        "Amber": Translations(ja: "アンバー", fr: "Ambre", es: "Ámbar", ko: "호박색"),
        "An icon in the top-right menu bar. Click it to open the dashboard.": Translations(ja: "右上のメニューバーにあるアイコン。クリックでダッシュボードを開きます。", fr: "Une icône dans la barre des menus. Cliquez pour ouvrir le panneau.", es: "Un icono en la barra de menús superior. Haz clic para abrir el panel.", ko: "오른쪽 상단 메뉴 막대 아이콘입니다. 클릭하면 대시보드가 열립니다."),
        "App Language": Translations(ja: "アプリ言語", fr: "Langue de l’app", es: "Idioma de la app", ko: "앱 언어"),
        "Appearance": Translations(ja: "外観", fr: "Apparence", es: "Apariencia", ko: "화면 모드"),
        "At least one module must remain enabled.": Translations(ja: "少なくとも1つのモジュールを有効にしてください。", fr: "Au moins un module doit rester activé.", es: "Al menos un módulo debe permanecer activo.", ko: "최소 하나의 모듈을 켜 두어야 합니다."),
        "Auto (AC / Battery)": Translations(ja: "自動（電源 / バッテリー）", fr: "Auto (Secteur / Batterie)", es: "Auto (CA / Batería)", ko: "자동(전원 / 배터리)"),
        "Auto (Center in Full Screen)": Translations(ja: "自動（フルスクリーン時は中央）", fr: "Auto (centré en plein écran)", es: "Auto (centrado en pantalla completa)", ko: "자동(전체 화면에서 중앙)"),
        "Auto-Hide When Not Hovered": Translations(ja: "カーソルが離れたら画面端に隠す", fr: "Masquer quand le pointeur s’éloigne", es: "Ocultar al retirar el cursor", ko: "마우스가 벗어나면 가장자리로 숨기기"),
        "Auto-Detect Display (Recommended)": Translations(ja: "ディスプレイ自動検出（推奨）", fr: "Détection automatique (recommandé)", es: "Detección automática (recomendado)", ko: "디스플레이 자동 감지(권장)"),
        "Avg": Translations(ja: "平均", fr: "Moy.", es: "Prom.", ko: "평균"),
        "Back": Translations(ja: "戻る", fr: "Précédent", es: "Atrás", ko: "뒤로"),
        "Bank": Translations(ja: "予備", fr: "Réserve", es: "Reserva", ko: "여유분"),
        "Banked resets available": Translations(ja: "利用可能な予備リセット", fr: "Réinitialisations en réserve", es: "Reinicios en reserva disponibles", ko: "사용 가능한 예비 초기화"),
        "Battery": Translations(ja: "バッテリー", fr: "Batterie", es: "Batería", ko: "배터리"),
        "Blue": Translations(ja: "ブルー", fr: "Bleu", es: "Azul", ko: "파랑"),
        "Bottom": Translations(ja: "下", fr: "Bas", es: "Abajo", ko: "아래"),
        "Break Over": Translations(ja: "休憩終了", fr: "Pause terminée", es: "Fin del descanso", ko: "휴식 종료"),
        "Break’s over. Ready for your next focus session.": Translations(ja: "休憩が終わりました。次の集中セッションを始めましょう。", fr: "La pause est finie. Prêt pour la prochaine session.", es: "Se acabó el descanso. Listo para seguir.", ko: "휴식이 끝났습니다. 다음 집중 세션을 시작하세요."),
        "Cancel": Translations(ja: "キャンセル", fr: "Annuler", es: "Cancelar", ko: "취소"),
        "Change anytime in Settings › General.": Translations(ja: "設定 › 一般 からいつでも変更できます。", fr: "Modifiable à tout moment dans Réglages › Général.", es: "Cámbialo cuando quieras en Ajustes › General.", ko: "설정 › 일반에서 언제든 변경할 수 있습니다."),
        "ChatGPT sign-in expired": Translations(ja: "ChatGPT のログイン期限切れ", fr: "Session ChatGPT expirée", es: "Sesión de ChatGPT caducada", ko: "ChatGPT 로그인 만료됨"),
        "Check usage anytime": Translations(ja: "いつでも使用量を確認", fr: "Consultez vos quotas à tout moment", es: "Consulta el uso cuando quieras", ko: "언제든 사용량 확인"),
        "Check usage from the screen edge": Translations(ja: "画面端から使用量を確認", fr: "Consultez les quotas depuis le bord", es: "Consulta el uso desde el borde", ko: "화면 가장자리에서 사용량 확인"),
        "Checking…": Translations(ja: "確認中…", fr: "Vérification…", es: "Comprobando…", ko: "확인 중…"),
        "Choose at least one. If all are turned off, the Menu Bar icon stays enabled.": Translations(ja: "1つ以上選択してください。すべてオフにするとメニューバーのみ残ります。", fr: "Choisissez-en au moins un. Sinon, la barre des menus reste active.", es: "Elige al menos uno. Si apagas todos, quedará la barra de menús.", ko: "하나 이상 선택하세요. 모두 끄면 메뉴 막대 아이콘만 유지됩니다."),
        "Choose at least one. You can change this anytime in Settings › General.": Translations(ja: "1つ以上選択してください。設定 › 一般 でいつでも変更できます。", fr: "Choisissez-en au moins un. Modifiable dans Réglages › Général.", es: "Elige al menos uno. Cámbialo en Ajustes › General.", ko: "하나 이상 선택하세요. 설정 › 일반에서 언제든 바꿀 수 있습니다."),
        "Classic Notch": Translations(ja: "クラシックノッチ", fr: "Encoche classique", es: "Notch clásico", ko: "클래식 노치"),
        "Classic Notch (Flush Top)": Translations(ja: "クラシックノッチ（上端フィット）", fr: "Encoche classique (collée en haut)", es: "Notch clásico (al ras)", ko: "클래식 노치(상단 밀착)"),
        "Classic Notch stays centered at the top edge and doesn’t move to side bubbles.": Translations(ja: "クラシックノッチは上端中央に固定され、サイドバブルには移動しません。", fr: "L’encoche classique reste centrée en haut sans passer en bulle latérale.", es: "El notch clásico se mantiene centrado arriba sin pasar a burbuja lateral.", ko: "클래식 노치는 상단 중앙에 고정되며 측면 버블로 이동하지 않습니다."),
        "Classic notch: The top corners curve outward into the bezel, content sits on both sides, and progress traces the notch outline.": Translations(ja: "ノッチ型：上端の角がベゼルに溶け込み、左右に情報、外周に進捗が表示されます。", fr: "Encoche : les coins supérieurs épousent la bordure et la progression suit le contour.", es: "Notch: las esquinas se funden con el bisel y el progreso recorre el contorno.", ko: "노치형: 상단 모서리가 베젤에 자연스럽게 이어지고 윤곽선을 따라 진행률이 표시됩니다."),
        "Clear All": Translations(ja: "すべて消去", fr: "Tout effacer", es: "Borrar todo", ko: "모두 지우기"),
        "Clear all study history?": Translations(ja: "学習履歴をすべて消去しますか？", fr: "Effacer tout l’historique d’étude ?", es: "¿Borrar todo el historial de estudio?", ko: "모든 학습 기록을 지울까요?"),
        "Click": Translations(ja: "クリック", fr: "Clic", es: "Clic", ko: "클릭"),
        "Click Tokenisle": Translations(ja: "Tokenisle をクリック", fr: "Cliquez sur Tokenisle", es: "Haz clic en Tokenisle", ko: "Tokenisle 클릭"),
        "Click Outside": Translations(ja: "外側をクリック", fr: "Clic extérieur", es: "Clic fuera", ko: "바깥 클릭"),
        "Click a button, then press a new shortcut. Press Esc to cancel.": Translations(ja: "ボタンをクリックしてから新しいショートカットを押してください（Esc で中止）。", fr: "Cliquez puis saisissez un raccourci. Échap pour annuler.", es: "Haz clic y pulsa el nuevo atajo. Esc para cancelar.", ko: "버튼을 누른 뒤 새 단축키를 입력하세요. Esc로 취소합니다."),
        "Click the menu bar icon": Translations(ja: "メニューバーアイコンをクリック", fr: "Cliquez sur l’icône de la barre des menus", es: "Haz clic en la barra de menús", ko: "메뉴 막대 아이콘 클릭"),
        "Click to type a custom duration": Translations(ja: "クリックして時間を直接入力", fr: "Cliquez pour saisir une durée", es: "Clic para escribir una duración", ko: "클릭하여 직접 시간 입력"),
        "Click · Right-Click · ⌥Click · Swipe Up": Translations(ja: "クリック · 右クリック · ⌥クリック · 上スワイプ", fr: "Clic · Clic droit · ⌥Clic · Balayer vers le haut", es: "Clic · Clic der. · ⌥Clic · Deslizar arriba", ko: "클릭 · 우클릭 · ⌥클릭 · 위로 쓸기"),
        "Close": Translations(ja: "閉じる", fr: "Fermer", es: "Cerrar", ko: "닫기"),
        "Close panel": Translations(ja: "パネルを閉じる", fr: "Fermer le panneau", es: "Cerrar panel", ko: "패널 닫기"),
        "Collapse": Translations(ja: "折りたたむ", fr: "Réduire", es: "Contraer", ko: "접기"),
        "Collapses the card. A two-finger swipe up on the card works too.": Translations(ja: "カードを閉じます。2本指の上スワイプでも閉じられます。", fr: "Réduit la carte. Un balayage à deux doigts vers le haut fonctionne aussi.", es: "Contrae la tarjeta. También funciona deslizando dos dedos arriba.", ko: "카드를 접습니다. 두 손가락으로 위로 쓸어 올려도 닫힙니다."),
        "Color palette": Translations(ja: "カラーパレット", fr: "Palette de couleurs", es: "Paleta de colores", ko: "색상 팔레트"),
        "Colors": Translations(ja: "カラー", fr: "Couleurs", es: "Colores", ko: "색상"),
        "Compact Card": Translations(ja: "ミニカード", fr: "Mini-carte", es: "Tarjeta compacta", ko: "미니 카드"),
        "Complete a focus session, or finish or reset a stopwatch session of at least 1 minute, to see it here.": Translations(ja: "集中セッションを完了するか、1分以上のストップウォッチを完了／リセットすると記録されます。", fr: "Terminez une session ou un chronomètre d’au moins 1 min pour l’afficher ici.", es: "Completa una sesión o detén un cronómetro de al menos 1 min para verlo aquí.", ko: "집중 세션을 완료하거나 1분 이상 스톱워치를 완료/초기화하면 여기에 기록됩니다."),
        "Completion Card": Translations(ja: "完了カード", fr: "Carte de fin", es: "Tarjeta de fin", ko: "완료 카드"),
        "Connect": Translations(ja: "接続", fr: "Connecter", es: "Conectar", ko: "연결"),
        "Connect AI platforms in Settings › AI Usage. Claude automatically detects your local Claude Code sign-in.": Translations(ja: "AIプラットフォームは 設定 › AI使用量 で接続します。Claude はローカルのログインを自動検出します。", fr: "Connectez vos plateformes dans Réglages › Usage IA. Claude détecte votre session locale.", es: "Conecta plataformas en Ajustes › Uso de IA. Claude detecta tu sesión local.", ko: "설정 › AI 사용량에서 플랫폼을 연결하세요. Claude는 로컬 로그인을 자동 감지합니다."),
        "Connect Gemini": Translations(ja: "Gemini を接続", fr: "Connecter Gemini", es: "Conectar Gemini", ko: "Gemini 연결"),
        "Connect Muse": Translations(ja: "Muse を接続", fr: "Connecter Muse", es: "Conectar Muse", ko: "Muse 연결"),
        "Connected — no usage data yet": Translations(ja: "接続済み — 使用量データなし", fr: "Connecté — aucune donnée", es: "Conectado — sin datos aún", ko: "연결됨 — 사용량 데이터 없음"),
        "Couldn’t enable Launch at Login (make sure Tokenisle is in the Applications folder).": Translations(ja: "ログイン時の起動を有効にできませんでした（アプリケーションフォルダ内にあるか確認してください）。", fr: "Impossible d’activer l’ouverture à la connexion (placez Tokenisle dans Applications).", es: "No se pudo activar el inicio automático (comprueba que esté en Aplicaciones).", ko: "로그인 시 자동 실행을 켤 수 없습니다(응용 프로그램 폴더에 있는지 확인하세요)."),
        "Credentials expired": Translations(ja: "認証情報の期限切れ", fr: "Identifiants expirés", es: "Credenciales caducadas", ko: "인증 정보 만료됨"),
        "Crit": Translations(ja: "危険", fr: "Crit.", es: "Crít.", ko: "위험"),
        "Custom": Translations(ja: "カスタム", fr: "Perso", es: "Personalizado", ko: "사용자 지정"),
        "Custom Focus Duration": Translations(ja: "カスタム集中時間", fr: "Durée de concentration", es: "Duración personalizada", ko: "사용자 지정 집중 시간"),
        "Customize light/dark palette": Translations(ja: "ライト／ダーク配色を調整", fr: "Personnaliser la palette", es: "Personalizar paleta", ko: "라이트/다크 색상 조정"),
        "Cyan": Translations(ja: "シアン", fr: "Cyan", es: "Cian", ko: "시안"),
        "Cycle": Translations(ja: "サイクル", fr: "Cycle", es: "Ciclo", ko: "주기"),
        "Dark": Translations(ja: "ダーク", fr: "Sombre", es: "Oscuro", ko: "다크"),
        "Dark Palette": Translations(ja: "ダークテーマ", fr: "Thème sombre", es: "Tema oscuro", ko: "다크 테마"),
        "Delete tag": Translations(ja: "タグを削除", fr: "Supprimer l’étiquette", es: "Eliminar etiqueta", ko: "태그 삭제"),
        "Delete this session": Translations(ja: "この記録を削除", fr: "Supprimer cette session", es: "Eliminar esta sesión", ko: "이 기록 삭제"),
        "Details": Translations(ja: "詳細", fr: "Détails", es: "Detalles", ko: "세부 정보"),
        "claude.ai backup: not connected": Translations(ja: "claude.ai バックアップ：未接続", fr: "Secours claude.ai : non connecté", es: "Respaldo claude.ai: sin conectar", ko: "claude.ai 백업: 연결 안 됨"),
        "Not signed in to claude.ai": Translations(ja: "claude.ai に未ログイン", fr: "Non connecté à claude.ai", es: "Sin sesión en claude.ai", ko: "claude.ai에 로그인되지 않음"),
        "Connected to claude.ai · last read ": Translations(ja: "claude.ai に接続済み · 最終読み取り ", fr: "Connecté à claude.ai · dernière lecture ", es: "Conectado a claude.ai · última lectura ", ko: "claude.ai 연결됨 · 마지막 읽기 "),
        "Connected to claude.ai; used whenever Anthropic's endpoint can't answer": Translations(ja: "claude.ai に接続済み。Anthropic の API が読めないときはこちらを使います", fr: "Connecté à claude.ai ; utilisé quand l’API d’Anthropic ne répond pas", es: "Conectado a claude.ai; se usa cuando la API de Anthropic no responde", ko: "claude.ai 연결됨. Anthropic API를 읽을 수 없을 때 사용합니다"),
        "Anthropic's endpoint is rate limited. Next try: ": Translations(ja: "Anthropic の API は制限中。次の試行：", fr: "L’API d’Anthropic est limitée. Prochain essai : ", es: "La API de Anthropic está limitada. Próximo intento: ", ko: "Anthropic API 제한 중. 다음 시도: "),
        "Sign In Again": Translations(ja: "再ログイン", fr: "Se reconnecter", es: "Volver a iniciar sesión", ko: "다시 로그인"),
        "Connect claude.ai": Translations(ja: "claude.ai に接続", fr: "Connecter claude.ai", es: "Conectar claude.ai", ko: "claude.ai 연결"),
        "Anthropic's usage endpoint shares one small limit with the Claude desktop app and Claude Code, so it often answers \"too many requests\", and its credentials sometimes expire. Once connected, the 5-hour and 7-day usage is read from claude.ai whenever it can't answer. Sign in once inside Tokenisle; the sign-in stays on this Mac.": Translations(ja: "Anthropic の使用量 API は Claude デスクトップ版・Claude Code と小さな上限を共有しているため、よく「リクエストが多すぎます」と返し、認証情報が切れることもあります。接続すると、読めないときは claude.ai から 5 時間と 7 日の使用量を読み取ります。Tokenisle 内で一度ログインするだけで、ログイン情報はこの Mac にのみ残ります。", fr: "L’API d’usage d’Anthropic partage une petite limite avec l’app Claude et Claude Code ; elle répond souvent « trop de requêtes » et ses identifiants expirent parfois. Une fois connecté, l’usage 5 h et 7 j est lu sur claude.ai quand elle ne répond pas. Connectez-vous une fois dans Tokenisle ; la session reste sur ce Mac.", es: "La API de uso de Anthropic comparte un límite pequeño con la app de Claude y Claude Code, así que a menudo responde «demasiadas solicitudes» y sus credenciales a veces caducan. Al conectar, el uso de 5 h y 7 días se lee de claude.ai cuando no responde. Inicia sesión una vez en Tokenisle; la sesión queda en este Mac.", ko: "Anthropic 사용량 API는 Claude 데스크톱 앱, Claude Code와 작은 한도를 함께 써서 자주 '요청이 너무 많음'을 반환하고, 인증 정보가 만료되기도 합니다. 연결하면 읽을 수 없을 때 claude.ai에서 5시간·7일 사용량을 읽습니다. Tokenisle에서 한 번만 로그인하면 되며, 로그인 정보는 이 Mac에만 남습니다."),
        "Signed in to claude.ai. Reading usage…": Translations(ja: "claude.ai にログインしました。使用量を読み取り中…", fr: "Connecté à claude.ai. Lecture de l’usage…", es: "Sesión iniciada en claude.ai. Leyendo el uso…", ko: "claude.ai에 로그인했습니다. 사용량을 읽는 중…"),
        "Sign in to claude.ai and this finishes by itself. If Google sign-in gets stuck, use email and a code instead.": Translations(ja: "claude.ai にログインすると自動で完了します。Google ログインで止まる場合は、メールとコードでログインしてください。", fr: "Connectez-vous à claude.ai et tout se termine seul. Si la connexion Google bloque, utilisez l’e-mail et un code.", es: "Inicia sesión en claude.ai y termina solo. Si el inicio con Google se atasca, usa el correo y un código.", ko: "claude.ai에 로그인하면 자동으로 완료됩니다. Google 로그인이 멈추면 이메일과 코드로 로그인하세요."),
        "Reload": Translations(ja: "再読み込み", fr: "Recharger", es: "Recargar", ko: "새로고침"),
        "Done": Translations(ja: "完了", fr: "Terminé", es: "Listo", ko: "완료"),
        "Sign in to claude.ai again": Translations(ja: "claude.ai に再ログイン", fr: "Reconnectez-vous à claude.ai", es: "Vuelve a iniciar sesión en claude.ai", ko: "claude.ai에 다시 로그인"),
        "Disconnect": Translations(ja: "切断", fr: "Déconnecter", es: "Desconectar", ko: "연결 해제"),
        "Disconnected — connect": Translations(ja: "切断済み — 再接続", fr: "Déconnecté — connecter", es: "Desconectado — conectar", ko: "연결 해제됨 — 연결"),
        "Display": Translations(ja: "表示", fr: "Affichage", es: "Pantalla", ko: "표시"),
        "Display Style": Translations(ja: "ディスプレイ形状", fr: "Style d’écran", es: "Estilo de pantalla", ko: "디스플레이 형태"),
        "Drag around the ring to set the focus length: one turn is 60 min in 5-minute steps, each extra turn adds an hour. Click the time for an exact length.": Translations(ja: "リングをドラッグして集中時間を設定：1周60分・5分刻み、1周ごとに+1時間。時間をクリックすると正確に入力できます。", fr: "Faites glisser autour de l’anneau : un tour = 60 min par pas de 5 min, +1 h par tour. Cliquez sur l’heure pour une durée exacte.", es: "Arrastra el anillo: una vuelta son 60 min en pasos de 5 min, +1 h por vuelta. Haz clic en la hora para una duración exacta.", ko: "링을 드래그해 집중 시간을 설정하세요: 한 바퀴 60분, 5분 단위, 한 바퀴마다 +1시간. 시간을 클릭하면 정확히 입력할 수 있어요."),
        "Drag the panel to a left or right screen edge to snap it into a 3pt pulsing blue strip; hover over it to slide out the full panel. You can also hide the strip when idle.": Translations(ja: "パネルを画面の左右端にドラッグすると青いバーに吸着し、ホバーで再展開します。待機時の非表示も可能です。", fr: "Glissez le panneau vers un bord pour le réduire en barre bleue ; survolez pour le rouvrir.", es: "Arrastra el panel a un borde para acoplarlo como barra azul; pasa el cursor para abrirlo.", ko: "패널을 화면 좌우 가장자리로 끌면 파란 막대로 붙고, 마우스를 올리면 펼쳐집니다."),
        "Drag to reorder": Translations(ja: "ドラッグして並び替え", fr: "Glisser pour réorganiser", es: "Arrastrar para ordenar", ko: "드래그하여 순서 변경"),
        "Durations": Translations(ja: "時間設定", fr: "Durées", es: "Duraciones", ko: "시간 설정"),
        "Tokenisle": Translations(ja: "Tokenisle", fr: "Tokenisle", es: "Tokenisle", ko: "Tokenisle"),
        "Tokenisle Position": Translations(ja: "Tokenisle の位置", fr: "Position de Tokenisle", es: "Posición de Tokenisle", ko: "Tokenisle 위치"),
        "Tokenisle is off. Turn it on to use these settings.": Translations(ja: "Tokenisle はオフです。設定を使うにはオンにしてください。", fr: "Tokenisle est désactivée. Activez-la pour utiliser ces réglages.", es: "Tokenisle está desactivada. Actívala para usar estos ajustes.", ko: "Tokenisle가 꺼져 있습니다. 설정을 쓰려면 켜세요."),
        "Tokenisle shows your highest-usage AI platform, with no timer.": Translations(ja: "タイマーなしで最も使用率の高いAIプラットフォームを表示します。", fr: "Affiche la plateforme IA la plus utilisée, sans minuteur.", es: "Muestra la plataforma de IA con más uso, sin temporizador.", ko: "타이머 없이 사용량이 가장 높은 AI 플랫폼만 표시합니다."),
        "Eco": Translations(ja: "省電力", fr: "Éco", es: "Eco", ko: "절전"),
        "Edge Side": Translations(ja: "配置側", fr: "Côté", es: "Borde", ko: "배치 위치"),
        "Editing the palette of the current appearance": Translations(ja: "現在の外観モードの配色を編集中", fr: "Édition de la palette du thème actuel", es: "Editando la paleta del tema actual", ko: "현재 화면 모드의 색상 편집 중"),
        "Enable Global Shortcuts": Translations(ja: "グローバルショートカットを有効にする", fr: "Activer les raccourcis globaux", es: "Activar atajos globales", ko: "전역 단축키 활성화"),
        "Enable Study Timer in General first.": Translations(ja: "先に「一般」で学習タイマーを有効にしてください。", fr: "Activez d’abord le minuteur dans Général.", es: "Activa primero el temporizador en General.", ko: "먼저 일반 설정에서 학습 타이머를 켜세요."),
        "Enable Study Timer, Tokenisle, and Completion Card first.": Translations(ja: "先に学習タイマー・Tokenisle・完了カードを有効にしてください。", fr: "Activez d’abord le minuteur, Tokenisle et la carte de fin.", es: "Activa primero temporizador, Tokenisle y tarjeta de fin.", ko: "먼저 학습 타이머, Tokenisle, 완료 카드를 켜세요."),
        "Entered as remaining %: a platform turns yellow when what is left drops to the Warn value or below, and red at the Crit value or below. When any connected platform crosses one, both its card and the menu bar badge alert.": Translations(ja: "残量の割合で入力：残りが黄色のしきい値以下で黄色、赤のしきい値以下で赤になります。接続中のいずれかのプラットフォームが達すると、カードとメニューバーのバッジも警告表示になります。", fr: "Saisi en % restant : une plateforme passe au jaune quand ce qui reste descend au seuil d’alerte ou en dessous, et au rouge au seuil critique ou en dessous. Dès qu’une plateforme connectée en franchit un, sa carte et la pastille de la barre des menus l’indiquent.", es: "Se introduce como % restante: una plataforma se vuelve amarilla cuando lo que queda baja al valor de aviso o menos, y roja al valor crítico o menos. Si cualquier plataforma conectada cruza uno, su tarjeta y la insignia de la barra de menús lo indican.", ko: "남은 비율로 입력: 남은 양이 노랑 기준 이하로 떨어지면 노랑, 빨강 기준 이하로 떨어지면 빨강이 됩니다. 연결된 플랫폼 중 하나라도 기준에 닿으면 카드와 메뉴 막대 배지가 함께 경고합니다."),
        "Entry Points": Translations(ja: "表示場所", fr: "Points d’accès", es: "Puntos de acceso", ko: "진입 위치"),
        "Esc: collapse": Translations(ja: "Esc: 閉じる", fr: "Échap : réduire", es: "Esc: contraer", ko: "Esc: 접기"),
        "Every surface shows what is left: numbers and bars go down as quota is used, e.g. “89% left”.": Translations(ja: "すべての画面で残量を表示します（例：「残り 89%」）。使用に応じてバーが減少します。", fr: "Tout affiche le quota restant (ex. « 89% restant ») et la barre diminue à l’usage.", es: "Todo muestra lo restante (ej. «89% restante») y la barra baja con el uso.", ko: "모든 화면에 남은 비율(예: 89% 남음)이 표시되며 사용 시 막대가 줄어듭니다."),
        "Every surface shows what is used: numbers and bars go up as quota is used.": Translations(ja: "すべての画面で使用率を表示します。使用に応じてバーが増加します。", fr: "Tout affiche le quota utilisé et la barre augmente avec l’usage.", es: "Todo muestra el porcentaje usado y la barra sube con el uso.", ko: "모든 화면에 사용한 비율이 표시되며 사용 시 막대가 늘어납니다."),
        "Expand Full Dashboard on First Click": Translations(ja: "1回のクリックでフルパネルを展開", fr: "Ouvrir le panneau complet au 1er clic", es: "Abrir panel completo al primer clic", ko: "한 번 클릭으로 전체 패널 펼치기"),
        "Featured": Translations(ja: "おすすめ", fr: "Recommandé", es: "Destacado", ko: "추천"),
        "Finish & Log Session": Translations(ja: "完了して記録", fr: "Terminer et enregistrer", es: "Finalizar y guardar", ko: "완료 및 기록"),
        "Finish and log session": Translations(ja: "完了して記録する", fr: "Terminer et enregistrer la session", es: "Finalizar y guardar sesión", ko: "완료하고 기록하기"),
        "Floating Pill": Translations(ja: "フローティングピル", fr: "Pilule flottante", es: "Píldora flotante", ko: "플로팅 캡슐"),
        "Floating pill: Sits 6pt below the top edge, aligned with the system islands, with progress tracing the pill outline.": Translations(ja: "フローティングピル：上端から6pt下に配置され、外周に沿って進捗が光ります。", fr: "Pilule flottante : placée à 6 pt du bord supérieur, alignée sur les îlots système.", es: "Píldora flotante: a 6 pt del borde superior, alineada con las islas del sistema.", ko: "플로팅 캡슐: 상단에서 6pt 아래에 위치하며 외곽선을 따라 진행률이 표시됩니다."),
        "Focus": Translations(ja: "集中", fr: "Concentration", es: "Concentración", ko: "집중"),
        "Focus Complete": Translations(ja: "集中完了", fr: "Session terminée", es: "Concentración completada", ko: "집중 완료"),
        "Focus Duration": Translations(ja: "集中時間", fr: "Durée de concentration", es: "Duración de enfoque", ko: "집중 시간"),
        "Every length shows in minutes. Focus and quick lengths take minutes (25, 1.5), M:SS (1:30) or 1h30m, 1 sec – 5 hr. Up to 5 quick lengths, no repeats; under the timer, drag them to reorder, drag one up or down to remove it, click ＋ to add, right-click to change. Duration changes take effect on the next session; an active phase finishes at its original length.": Translations(ja: "すべての時間は分で表示されます。集中時間とクイック時間は分（25、1.5）、分:秒（1:30）、1h30m で入力でき、1 秒〜5 時間です。クイック時間は最大 5 個で重複なし。タイマーの下でドラッグして並べ替え、上か下へドラッグして削除、＋ で追加、右クリックで変更できます。計時中の変更は次のセッションから反映され、進行中の区間は元の長さで終わります。", fr: "Toutes les durées sont en minutes. Concentration et durées rapides : minutes (25, 1.5), M:SS (1:30) ou 1h30m, de 1 s à 5 h. Jusqu’à 5 durées rapides, sans doublon ; sous le minuteur, faites-les glisser pour les réordonner, vers le haut ou le bas pour en retirer une, ＋ pour en ajouter, clic droit pour modifier. Un changement s’applique à la session suivante ; la phase en cours garde sa durée.", es: "Todas las duraciones se muestran en minutos. Enfoque y duraciones rápidas: minutos (25, 1.5), M:SS (1:30) o 1h30m, de 1 s a 5 h. Hasta 5 duraciones rápidas, sin repetir; bajo el temporizador, arrástralas para reordenar, hacia arriba o abajo para quitar una, ＋ para añadir, clic derecho para cambiar. Los cambios se aplican en la siguiente sesión; la fase en curso mantiene su duración.", ko: "모든 시간은 분 단위로 표시됩니다. 집중 시간과 빠른 시간은 분(25, 1.5), 분:초(1:30), 1h30m으로 입력하며 1초–5시간입니다. 빠른 시간은 최대 5개, 중복 없음. 타이머 아래에서 드래그해 순서 변경, 위나 아래로 끌어내 삭제, ＋로 추가, 우클릭으로 수정합니다. 진행 중 변경은 다음 세션부터 적용되고, 현재 구간은 원래 길이로 끝납니다."),
        "Focus length dial": Translations(ja: "集中時間ダイヤル", fr: "Cadran de durée", es: "Dial de duración", ko: "집중 시간 다이얼"),
        "Tokenisle never covers the system’s Dynamic Island. It moves to a side bubble while music or the camera is active, and returns to the center in full screen once the menu bar hides.": Translations(ja: "Tokenisle はシステムの Dynamic Island を覆いません。音楽再生やカメラ使用中は横のバブルに譲り、フルスクリーンでメニューバーが隠れると中央に戻ります。", fr: "Tokenisle ne masque jamais l’îlot système : il passe en bulle latérale pendant la musique ou la caméra, et revient au centre en plein écran.", es: "Tokenisle nunca tapa la isla del sistema: pasa a burbuja lateral con música o cámara y vuelve al centro en pantalla completa.", ko: "Tokenisle는 시스템 Dynamic Island를 가리지 않습니다. 음악이나 카메라 사용 중엔 옆 버블로 비켜나고 전체 화면에서 다시 중앙으로 돌아옵니다."),
        "Forward": Translations(ja: "進む", fr: "Suivant", es: "Adelante", ko: "앞으로"),
        "Full Dashboard": Translations(ja: "フルパネル", fr: "Panneau complet", es: "Panel completo", ko: "전체 패널"),
        "Full Screen": Translations(ja: "フルスクリーン", fr: "Plein écran", es: "Pantalla completa", ko: "전체 화면"),
        "Full screen: With the menu bar and system island hidden, Tokenisle returns to the center even while music plays.": Translations(ja: "フルスクリーン：メニューバーとシステム島が隠れると、音楽再生中でも中央に戻ります。", fr: "Plein écran : barre des menus masquée, Tokenisle revient au centre même avec la musique.", es: "Pantalla completa: al ocultarse la barra, Tokenisle vuelve al centro incluso con música.", ko: "전체 화면: 메뉴 막대가 숨겨지면 음악 재생 중에도 중앙으로 돌아옵니다."),
        "General": Translations(ja: "一般・言語", fr: "Général", es: "General", ko: "일반 및 언어"),
        "Gestures": Translations(ja: "ジェスチャー", fr: "Gestes", es: "Gestos", ko: "제스처"),
        "Get Started": Translations(ja: "はじめる", fr: "Commencer", es: "Empezar", ko: "시작하기"),
        "Glance while collapsed": Translations(ja: "折りたたんだまま確認", fr: "Aperçu en mode réduit", es: "Vistazo al contraer", ko: "접힌 상태에서 한눈에"),
        "Glass": Translations(ja: "ガラス", fr: "Verre", es: "Cristal", ko: "유리"),
        "Glass Opacity": Translations(ja: "ガラスの不透明度", fr: "Opacité du verre", es: "Opacidad del cristal", ko: "유리 불투명도"),
        "Glass Tint": Translations(ja: "ガラスの色合い", fr: "Teinte du verre", es: "Tinte del cristal", ko: "유리 색조"),
        "Glass settings apply to the menu bar and edge panel (the Tokenisle stays pure black).": Translations(ja: "ガラス設定はメニューバーとエッジパネルに適用されます（Tokenisle は純黒のまま）。", fr: "Les réglages du verre s’appliquent au menu et au panneau latéral (Tokenisle reste noire).", es: "El cristal se aplica al menú y al panel lateral (Tokenisle sigue en negro puro).", ko: "유리 설정은 메뉴 막대와 가장자리 패널에 적용됩니다(Tokenisle는 순수 블랙 유지)."),
        "Glass tint and opacity apply to the menu bar popover and screen-edge panel; Tokenisle stays pure black to blend with the display.": Translations(ja: "ガラスの色合いと不透明度はメニューバーと画面端パネルに適用されます。Tokenisle はベゼルになじむ純黒のままです。", fr: "La teinte et l’opacité s’appliquent aux panneaux flottants ; Tokenisle reste noire.", es: "El tinte y la opacidad se aplican a los paneles flotantes; Tokenisle sigue en negro puro.", ko: "유리 색조와 불투명도는 메뉴 막대와 가장자리 패널에 적용되며, Tokenisle는 순수 블랙을 유지합니다."),
        "Global Shortcuts": Translations(ja: "グローバルショートカット", fr: "Raccourcis globaux", es: "Atajos globales", ko: "전역 단축키"),
        "Global shortcuts are off in Settings › General; turn them back on anytime.": Translations(ja: "設定 › 一般 でグローバルショートカットがオフになっています。", fr: "Les raccourcis globaux sont désactivés dans Réglages › Général.", es: "Los atajos globales están desactivados en Ajustes › General.", ko: "설정 › 일반에서 전역 단축키가 꺼져 있습니다."),
        "Glow": Translations(ja: "グロー", fr: "Lueur", es: "Brillo", ko: "광채"),
        "Glow / Progress Shimmer": Translations(ja: "グロー / 進捗の光沢", fr: "Lueur / Reflet", es: "Brillo / Destello", ko: "광채 / 진행 빛남"),
        "Glow Intensity": Translations(ja: "発光の強さ", fr: "Intensité de la lueur", es: "Intensidad del brillo", ko: "광채 강도"),
        "Glow and shimmer": Translations(ja: "発光と光沢", fr: "Lueur et éclat", es: "Brillo y destello", ko: "발광 및 빛남"),
        "Green": Translations(ja: "グリーン", fr: "Vert", es: "Verde", ko: "초록"),
        "Hidden (not polling)": Translations(ja: "非表示（更新停止中）", fr: "Masqué (pause)", es: "Oculto (sin sondeo)", ko: "숨김(갱신 중지)"),
        "Hidden-when-idle is disabled while only one entry point remains.": Translations(ja: "入口が1つだけのときは待機時非表示を無効にします。", fr: "Le masquage au repos est désactivé s’il ne reste qu’un seul accès.", es: "Ocultar en reposo se desactiva si solo queda un punto de acceso.", ko: "진입점이 하나만 남으면 대기 시 숨기기가 자동으로 비활성화됩니다."),
        "Hide Edge Strip When Idle": Translations(ja: "待機時にエッジバーを隠す", fr: "Masquer la barre latérale au repos", es: "Ocultar barra lateral en reposo", ko: "대기 시 가장자리 바 숨기기"),
        "Hide When Idle": Translations(ja: "待機時に非表示", fr: "Masquer au repos", es: "Ocultar en reposo", ko: "대기 시 숨기기"),
        "Hide When Idle is disabled while Tokenisle is the only enabled entry point.": Translations(ja: "入口が Tokenisle のみのときは待機時非表示が無効になります。", fr: "Masquer au repos est désactivé si Tokenisle est le seul accès.", es: "Ocultar en reposo se desactiva si Tokenisle es el único acceso.", ko: "Tokenisle만 켜져 있을 때는 대기 시 숨기기가 비활성화됩니다."),
        "Hide When Idle only applies while Study Timer is enabled.": Translations(ja: "「待機時に非表示」は学習タイマーがオンのときのみ有効です。", fr: "Masquer au repos nécessite le minuteur d’étude.", es: "Ocultar en reposo solo aplica con el temporizador activo.", ko: "대기 시 숨기기는 학습 타이머가 켜진 경우에만 적용됩니다."),
        "Hold 0.5s": Translations(ja: "0.5秒長押し", fr: "Maintenir 0,5 s", es: "Mantener 0,5 s", ko: "0.5초 길게 누르기"),
        "Hover Top": Translations(ja: "上端にホバー", fr: "Survol en haut", es: "Cursor arriba", ko: "상단 호버"),
        "Hover over the screen edge to see every platform’s usage and reset countdown; drag rows to reorder.": Translations(ja: "画面端にカーソルを合わせて全プラットフォームの使用量とリセット時間を確認できます。", fr: "Survolez le bord pour voir tous les quotas et comptes à rebours.", es: "Pasa el cursor por el borde para ver cuotas y reinicios.", ko: "화면 가장자리에 마우스를 올려 모든 플랫폼 사용량과 초기화 시간을 확인하세요."),
        "Hover to Expand": Translations(ja: "ホバーで自動展開", fr: "Ouvrir au survol", es: "Expandir al pasar el cursor", ko: "마우스 호버 시 자동 펼치기"),
        "Hover to Expand is disabled while Hide When Idle is active.": Translations(ja: "「待機時に非表示」がオンのため、ホバー展開はオフです。", fr: "Ouverture au survol désactivée tant que le masquage au repos est actif.", es: "Expandir al pasar está desactivado mientras Ocultar en reposo esté activo.", ko: "대기 시 숨기기가 켜져 있어 호버 펼치기가 비활성화되었습니다."),
        "Hover top in full screen: The menu bar and system island slide back in, and Tokenisle yields to the side bubble.": Translations(ja: "フルスクリーン時に上端へ移動：メニューバーが出ると即座に横バブルへ譲ります。", fr: "Survol haut en plein écran : la barre des menus revient et Tokenisle cède la place.", es: "Cursor arriba en pantalla completa: vuelve la barra y Tokenisle cede el centro.", ko: "전체 화면에서 상단 호버: 메뉴 막대가 나타나면 즉시 옆 버블로 비켜납니다."),
        "How Each Platform Connects": Translations(ja: "各プラットフォームの接続方法", fr: "Connexion des plateformes", es: "Cómo se conecta cada plataforma", ko: "플랫폼별 연결 방법"),
        "How do you want to use Tokenisle?": Translations(ja: "Tokenisle をどう使いますか？", fr: "Comment souhaitez-vous utiliser Tokenisle ?", es: "¿Cómo quieres usar Tokenisle?", ko: "Tokenisle를 어떻게 사용하시겠어요?"),
        "Hue": Translations(ja: "色相", fr: "Teinte", es: "Tono", ko: "색조"),
        "Idle": Translations(ja: "待機中", fr: "Repos", es: "Inactivo", ko: "대기"),
        "Idle desktop: No system island, so Tokenisle wraps the camera in the center.": Translations(ja: "待機デスクトップ：システム島がないため、カメラを囲んで中央に表示。", fr: "Bureau libre : aucun îlot système, Tokenisle entoure la caméra.", es: "Escritorio libre: sin isla del sistema, Tokenisle rodea la cámara.", ko: "대기 화면: 시스템 아일랜드가 없어 카메라 주변 중앙에 표시됩니다."),
        "In AI Usage Only mode, the edge strip stays visible so you never lose access.": Translations(ja: "AI使用量のみモードでは、アクセスできるようエッジバーが常時表示されます。", fr: "En mode Usage IA seul, la barre reste visible pour garder l’accès.", es: "En modo Solo uso de IA, la barra sigue visible para no perder acceso.", ko: "AI 사용량만 켜진 경우 접근을 잃지 않도록 가장자리 바가 항상 표시됩니다."),
        "Indigo": Translations(ja: "インディゴ", fr: "Indigo", es: "Índigo", ko: "인디고"),
        "Install Antigravity (agy)": Translations(ja: "Antigravity (agy) をインストール", fr: "Installer Antigravity (agy)", es: "Instalar Antigravity (agy)", ko: "Antigravity (agy) 설치"),
        "Interaction Gestures": Translations(ja: "操作ジェスチャー", fr: "Gestes d’interaction", es: "Gestos de interacción", ko: "상호작용 제스처"),
        "Invalid response": Translations(ja: "無効な応答", fr: "Réponse invalide", es: "Respuesta no válida", ko: "잘못된 응답"),
        "It’s the black pill around the camera at the top. Click once for the compact card, then click ⌄ for the full dashboard.": Translations(ja: "画面上部のカメラ周囲の黒いピルです。1回クリックでミニカード、⌄ でフルパネルを開きます。", fr: "C’est la pilule noire autour de la caméra. Un clic ouvre la mini-carte, ⌄ ouvre le panneau complet.", es: "Es la píldora negra junto a la cámara. Un clic abre la tarjeta compacta y ⌄ el panel completo.", ko: "상단 카메라 주변의 검은 알약입니다. 한 번 클릭하면 미니 카드, ⌄를 누르면 전체 패널이 열립니다."),
        "Language": Translations(ja: "言語", fr: "Langue", es: "Idioma", ko: "언어"),
        "Later": Translations(ja: "後で", fr: "Plus tard", es: "Más tarde", ko: "나중에"),
        "Check for Updates…": Translations(ja: "アップデートを確認…", fr: "Rechercher des mises à jour…", es: "Buscar actualizaciones…", ko: "업데이트 확인…"),
        "Automatically check for updates": Translations(ja: "アップデートを自動で確認", fr: "Rechercher les mises à jour automatiquement", es: "Buscar actualizaciones automáticamente", ko: "업데이트 자동 확인"),
        "Asks GitHub for a newer version at launch and at most once a day. Nothing about you is sent.": Translations(ja: "起動時に、その後は1日1回までGitHubで新しいバージョンを確認します。個人情報は送信されません。", fr: "Interroge GitHub au lancement, puis au plus une fois par jour. Aucune donnée personnelle n’est envoyée.", es: "Consulta GitHub al abrir y como máximo una vez al día. No se envía ningún dato personal.", ko: "실행할 때와 하루에 최대 한 번 GitHub에서 새 버전을 확인합니다. 개인 정보는 전송되지 않습니다."),
        "You’re up to date.": Translations(ja: "最新バージョンです。", fr: "Vous êtes à jour.", es: "Estás al día.", ko: "최신 버전입니다."),
        "Couldn’t check for updates. Try again later.": Translations(ja: "アップデートを確認できませんでした。後でもう一度お試しください。", fr: "Impossible de rechercher les mises à jour. Réessayez plus tard.", es: "No se pudo buscar actualizaciones. Inténtalo más tarde.", ko: "업데이트를 확인할 수 없습니다. 나중에 다시 시도하세요."),
        "Open Release Page": Translations(ja: "リリースページを開く", fr: "Ouvrir la page de la version", es: "Abrir la página de la versión", ko: "릴리스 페이지 열기"),
        "Launch at Login": Translations(ja: "ログイン時に起動", fr: "Lancer à l’ouverture", es: "Abrir al iniciar sesión", ko: "로그인 시 자동 실행"),
        "Left Edge": Translations(ja: "画面左端", fr: "Bord gauche", es: "Borde izquierdo", ko: "화면 왼쪽"),
        "Light": Translations(ja: "ライト", fr: "Clair", es: "Claro", ko: "라이트"),
        "Light Palette": Translations(ja: "ライトテーマ", fr: "Thème clair", es: "Tema claro", ko: "라이트 테마"),
        "Loading…": Translations(ja: "読み込み中…", fr: "Chargement…", es: "Cargando…", ko: "불러오는 중…"),
        "Long Break": Translations(ja: "長休憩", fr: "Pause longue", es: "Descanso largo", ko: "긴 휴식"),
        "Menu": Translations(ja: "メニュー", fr: "Menu", es: "Menú", ko: "메뉴"),
        "Menu Bar": Translations(ja: "メニューバー", fr: "Barre des menus", es: "Barra de menús", ko: "메뉴 막대"),
        "Menu Bar Icon": Translations(ja: "メニューバーアイコン", fr: "Icône barre des menus", es: "Icono de barra de menús", ko: "메뉴 막대 아이콘"),
        "Minimal Strip": Translations(ja: "ミニマルバー", fr: "Barre minimale", es: "Barra mínima", ko: "미니멀 바"),
        "Scroll or drag to pick hours, minutes and seconds, or type: 25 (min), 1:30 (min:sec), 1h30m or 90s. 1 sec – 5 hr.": Translations(ja: "スクロールかドラッグで時・分・秒を選ぶか、直接入力：25（分）、1:30（分:秒）、1h30m、90s。範囲：1 秒〜5 時間。", fr: "Faites défiler ou glissez pour choisir heures, minutes et secondes, ou saisissez : 25 (min), 1:30 (min:s), 1h30m ou 90s. 1 s – 5 h.", es: "Desplaza o arrastra para elegir horas, minutos y segundos, o escribe: 25 (min), 1:30 (min:s), 1h30m o 90s. 1 s – 5 h.", ko: "스크롤하거나 드래그해 시·분·초를 고르거나 직접 입력: 25(분), 1:30(분:초), 1h30m, 90s. 범위 1초–5시간."),
        "Mode": Translations(ja: "モード", fr: "Mode", es: "Modo", ko: "모드"),
        "Modules": Translations(ja: "モジュール", fr: "Modules", es: "Módulos", ko: "기능 모듈"),
        "Move the pointer to the screen edge": Translations(ja: "カーソルを画面端へ移動", fr: "Placez le curseur au bord de l’écran", es: "Mueve el cursor al borde", ko: "마우스를 화면 가장자리로 이동"),
        "Music": Translations(ja: "音楽", fr: "Musique", es: "Música", ko: "음악"),
        "Music playing: The system island takes the center, and Tokenisle moves to a 33pt side bubble 7.5pt to the right.": Translations(ja: "音楽再生中：システム島が中央を占め、Tokenisle は右 7.5pt 離れた 33pt バブルに移動します。", fr: "Musique active : l’îlot système prend le centre et Tokenisle passe en bulle à droite.", es: "Música activa: la isla del sistema ocupa el centro y Tokenisle pasa a burbuja derecha.", ko: "음악 재생 중: 시스템 아일랜드가 중앙을 차지하고 Tokenisle는 오른쪽 33pt 버블로 이동합니다."),
        "Needs ⌃ / ⌥ / ⌘": Translations(ja: "⌃ / ⌥ / ⌘ が必要", fr: "Nécessite ⌃ / ⌥ / ⌘", es: "Requiere ⌃ / ⌥ / ⌘", ko: "⌃ / ⌥ / ⌘ 필요"),
        "New Tag": Translations(ja: "新しいタグ", fr: "Nouvelle étiquette", es: "Nueva etiqueta", ko: "새 태그"),
        "New tag name": Translations(ja: "タグ名を入力…", fr: "Nom de l’étiquette…", es: "Nombre de etiqueta…", ko: "새 태그 이름…"),
        "Next": Translations(ja: "次へ", fr: "Suivant", es: "Siguiente", ko: "다음"),
        "Next: ": Translations(ja: "次へ: ", fr: "Suivant : ", es: "Siguiente: ", ko: "다음: "),
        "No local ChatGPT / Codex sign-in found (~/.codex/auth.json). Sign in to the ChatGPT app, then click Connect.": Translations(ja: "ローカルの ChatGPT / Codex ログイン（~/.codex/auth.json）が見つかりません。アプリでログインしてから接続してください。", fr: "Aucune session ChatGPT / Codex locale (~/.codex/auth.json). Connectez-vous dans l’app.", es: "No hay sesión local de ChatGPT / Codex (~/.codex/auth.json). Inicia sesión en la app.", ko: "로컬 ChatGPT / Codex 로그인(~/.codex/auth.json)이 없습니다. 앱에서 로그인 후 연결하세요."),
        "No local Claude Code sign-in found. Run claude in Terminal to sign in, then click Connect.": Translations(ja: "ローカルの Claude Code ログインが見つかりません。ターミナルで claude を実行してログインしてください。", fr: "Aucune session Claude Code locale. Lancez claude dans le Terminal pour vous connecter.", es: "No hay sesión local de Claude Code. Ejecuta claude en Terminal e inicia sesión.", ko: "로컬 Claude Code 로그인을 찾을 수 없습니다. 터미널에서 claude를 실행해 로그인하세요."),
        "No sessions in this period": Translations(ja: "この期間の記録はありません", fr: "Aucune session sur cette période", es: "Sin sesiones en este periodo", ko: "이 기간의 기록이 없습니다"),
        "No study sessions yet": Translations(ja: "学習記録がまだありません", fr: "Aucune session enregistrée", es: "Aún no hay sesiones", ko: "아직 학습 기록이 없습니다"),
        "Not a duration. Try 25, 1:30, 1h30m or 90s.": Translations(ja: "形式が無効です。25、1:30、1h30m、90s などを入力してください。", fr: "Durée invalide. Essayez 25, 1:30, 1h30m ou 90s.", es: "Duración inválida. Prueba 25, 1:30, 1h30m o 90s.", ko: "올바른 시간이 아닙니다. 25, 1:30, 1h30m, 90s 등을 입력하세요."),
        "Not linked": Translations(ja: "未接続", fr: "Non lié", es: "Sin vincular", ko: "미연결"),
        "Note: Due to macOS system protections, the system Music/Camera island still appears on top while media or capture is active.": Translations(ja: "注意：macOS の保護仕様により、メディア再生やカメラ使用中はシステム側の島が常に前面に表示されます。", fr: "Remarque : macOS affiche toujours l’îlot système au premier plan pendant les médias ou la caméra.", es: "Nota: por protección de macOS, la isla del sistema siempre aparece encima con música o cámara.", ko: "참고: macOS 시스템 보호 정책으로 미디어 또는 카메라 사용 시 시스템 아일랜드가 위에 표시됩니다."),
        "OK": Translations(ja: "OK", fr: "OK", es: "Aceptar", ko: "확인"),
        "OLED Floating Tokenisle": Translations(ja: "OLED フローティング Tokenisle", fr: "Tokenisle OLED flottante", es: "Tokenisle OLED flotante", ko: "OLED 플로팅 Tokenisle"),
        "OLED models have a floating camera pill, so Tokenisle sits below the top edge; notched models blend flush into the bezel. Auto-detection works for most Macs, or you can switch manually to preview.": Translations(ja: "OLEDモデルはカメラ周囲に浮かび、ノッチモデルは上端ベゼルになじみます。通常は自動検出のまま、プレビュー時は手動切替できます。", fr: "Les modèles OLED ont une pilule flottante ; les modèles à encoche se fondent dans la bordure.", es: "Los modelos OLED flotan bajo el borde superior; los modelos con notch se funden con el bisel.", ko: "OLED 모델은 상단 여백 아래에 뜨며, 노치 모델은 베젤에 밀착됩니다. 보통 자동 감지를 권장합니다."),
        "Offline": Translations(ja: "オフライン", fr: "Hors ligne", es: "Sin conexión", ko: "오프라인"),
        "Once signed in, you can close this Terminal window — Tokenisle will refresh your usage automatically.": Translations(ja: "ログイン完了後、このターミナルウィンドウを閉じても自動で更新されます。", fr: "Une fois connecté, vous pouvez fermer ce Terminal : l’actualisation est automatique.", es: "Al iniciar sesión puedes cerrar esta terminal; Tokenisle actualizará el uso.", ko: "로그인 후 터미널 창을 닫아도 Tokenisle가 사용량을 자동 갱신합니다."),
        "Open Dashboard": Translations(ja: "ダッシュボードを開く", fr: "Ouvrir le panneau", es: "Abrir panel", ko: "대시보드 열기"),
        "Open Tokenisle": Translations(ja: "Tokenisle を開く", fr: "Ouvrir Tokenisle", es: "Abrir Tokenisle", ko: "Tokenisle 열기"),
        "Open Full Dashboard": Translations(ja: "フルパネルを開く", fr: "Ouvrir le panneau complet", es: "Abrir panel completo", ko: "전체 패널 열기"),
        "Open Login Items": Translations(ja: "ログイン項目を開く", fr: "Ouvrir les éléments d’ouverture", es: "Abrir ítems de inicio", ko: "로그인 항목 열기"),
        "Open Settings": Translations(ja: "設定を開く", fr: "Ouvrir les réglages", es: "Abrir ajustes", ko: "설정 열기"),
        "Open Settings & Accounts": Translations(ja: "設定とアカウントを開く", fr: "Ouvrir réglages et comptes", es: "Abrir ajustes y cuentas", ko: "설정 및 계정 열기"),
        "Open full dashboard": Translations(ja: "フルパネルを開く", fr: "Ouvrir le panneau complet", es: "Abrir panel completo", ko: "전체 패널 열기"),
        "Open the menu bar dashboard for every platform’s usage and reset countdown, and drag rows to reorder. A badge dot warns when Claude runs high.": Translations(ja: "メニューバーから全プラットフォームの使用量とリセット時間を確認・並び替えできます。", fr: "Ouvrez le menu pour suivre vos quotas et réorganiser les plateformes.", es: "Abre la barra de menús para ver cuotas, reinicios y reordenar plataformas.", ko: "메뉴 막대에서 모든 플랫폼의 사용량과 초기화 시간을 확인하고 순서를 바꿀 수 있습니다."),
        "Panel Style": Translations(ja: "パネルスタイル", fr: "Style du panneau", es: "Estilo de panel", ko: "패널 스타일"),
        "Panel glass tint": Translations(ja: "パネルのガラス色", fr: "Teinte du verre du panneau", es: "Tinte de cristal del panel", ko: "패널 유리 색상"),
        "Pause": Translations(ja: "一時停止", fr: "Pause", es: "Pausar", ko: "일시정지"),
        "Performance": Translations(ja: "パフォーマンス", fr: "Performances", es: "Rendimiento", ko: "고성능"),
        "Pin panel": Translations(ja: "パネルを固定", fr: "Épingler le panneau", es: "Fijar panel", ko: "패널 고정"),
        "Pin panel open": Translations(ja: "パネルを開いたまま固定", fr: "Garder le panneau ouvert", es: "Mantener panel abierto", ko: "패널 고정 유지"),
        "Pink": Translations(ja: "ピンク", fr: "Rose", es: "Rosa", ko: "분홍"),
        "Platform Connections": Translations(ja: "プラットフォーム接続", fr: "Connexions aux plateformes", es: "Conexiones de plataformas", ko: "플랫폼 연결"),
        "Play Sound When a Phase Ends": Translations(ja: "フェーズ終了時にサウンドを再生", fr: "Son à la fin d’une phase", es: "Sonido al finalizar fase", ko: "단계 종료 시 알림음 재생"),
        "Pomodoro": Translations(ja: "ポモドーロ", fr: "Pomodoro", es: "Pomodoro", ko: "뽀모도로"),
        "Pomodoro and Stopwatch timers only. Completely offline — no network requests or credential reads.": Translations(ja: "ポモドーロとストップウォッチのみ。完全オフラインで通信や認証情報の読み取りを行いません。", fr: "Minuteurs uniquement, 100 % hors ligne sans requête réseau ni lecture d’identifiants.", es: "Solo temporizadores. Totalmente sin conexión ni lectura de credenciales.", ko: "뽀모도로와 스톱워치만 사용합니다. 완전 오프라인으로 동작합니다."),
        "Position": Translations(ja: "位置", fr: "Position", es: "Posición", ko: "위치"),
        "Position & Coexistence": Translations(ja: "位置とシステム島との共存", fr: "Position et cohabitation", es: "Posición y convivencia", ko: "위치 및 공존"),
        "Power & Eco Mode": Translations(ja: "電源・省電力モード", fr: "Alimentation et mode Éco", es: "Energía y modo Eco", ko: "전원 및 절전 모드"),
        "Power Policy": Translations(ja: "電源ポリシー", fr: "Stratégie d’alimentation", es: "Política de energía", ko: "전원 정책"),
        "Press Esc or click outside": Translations(ja: "Esc または外側をクリック", fr: "Échap ou clic à l’extérieur", es: "Esc o clic fuera", ko: "Esc 또는 바깥 클릭"),
        "Press shortcut…": Translations(ja: "ショートカットを入力…", fr: "Saisissez le raccourci…", es: "Pulsa el atajo…", ko: "단축키 입력…"),
        "Preview": Translations(ja: "プレビュー", fr: "Aperçu", es: "Vista previa", ko: "미리보기"),
        "Preview on Tokenisle": Translations(ja: "Tokenisle でプレビュー", fr: "Aperçu sur Tokenisle", es: "Probar en Tokenisle", ko: "Tokenisle에서 미리보기"),
        "Preview on Island": Translations(ja: "アイランドで実機プレビュー", fr: "Tester sur l’îlot", es: "Probar en la isla", ko: "아일랜드에서 미리보기"),
        "Purple": Translations(ja: "パープル", fr: "Violet", es: "Morado", ko: "보라"),
        "Quick start": Translations(ja: "クイックスタート", fr: "Démarrage rapide", es: "Inicio rápido", ko: "빠른 시작"),
        "Quit Tokenisle": Translations(ja: "Tokenisle を終了", fr: "Quitter Tokenisle", es: "Salir de Tokenisle", ko: "Tokenisle 종료"),
        "Quota": Translations(ja: "クォータ", fr: "Quota", es: "Cuota", ko: "할당량"),
        "Red": Translations(ja: "レッド", fr: "Rouge", es: "Rojo", ko: "빨강"),
        "Refresh": Translations(ja: "更新", fr: "Actualiser", es: "Actualizar", ko: "새로고침"),
        "Refresh AI Usage": Translations(ja: "AI使用量を更新", fr: "Actualiser l’usage IA", es: "Actualizar uso de IA", ko: "AI 사용량 새로고침"),
        "Refresh all AI usage": Translations(ja: "すべてのAI使用量を更新", fr: "Actualiser tout l’usage IA", es: "Actualizar todo el uso de IA", ko: "모든 AI 사용량 새로고침"),
        "Refresh AI usage": Translations(ja: "今すぐ更新", fr: "Actualiser maintenant", es: "Actualizar ahora", ko: "지금 새로고침"),
        "Refresh Interval": Translations(ja: "自動更新間隔", fr: "Intervalle d’actualisation", es: "Intervalo de actualización", ko: "자동 새로고침 간격"),
        "Remaining %": Translations(ja: "残量 %", fr: "% restant", es: "% restante", ko: "남은 비율 %"),
        "Rename tag": Translations(ja: "タグ名を変更", fr: "Renommer l’étiquette", es: "Renombrar etiqueta", ko: "태그 이름 변경"),
        "Request failed": Translations(ja: "リクエスト失敗", fr: "Échec de la requête", es: "Error en la solicitud", ko: "요청 실패"),
        "Request timed out": Translations(ja: "タイムアウト", fr: "Délai dépassé", es: "Tiempo agotado", ko: "요청 시간 초과"),
        "Reset": Translations(ja: "リセット", fr: "Réinitialiser", es: "Restablecer", ko: "초기화"),
        "Reset Both Palettes to Defaults": Translations(ja: "ライト／ダーク配色をすべて初期化", fr: "Réinitialiser les deux palettes", es: "Restablecer ambas paletas", ko: "라이트/다크 색상 모두 초기화"),
        "Reset Dark Palette": Translations(ja: "ダーク配色を初期化", fr: "Réinitialiser le thème sombre", es: "Restablecer paleta oscura", ko: "다크 색상 초기화"),
        "Reset Defaults": Translations(ja: "デフォルトに戻す", fr: "Valeurs par défaut", es: "Restablecer valores", ko: "기본값 복원"),
        "Reset Defaults (75% / 90%)": Translations(ja: "デフォルトに戻す (75% / 90%)", fr: "Défaut (75 % / 90 %)", es: "Por defecto (75 % / 90 %)", ko: "기본값 복원 (75% / 90%)"),
        "Reset Light Palette": Translations(ja: "ライト配色を初期化", fr: "Réinitialiser le thème clair", es: "Restablecer paleta clara", ko: "라이트 색상 초기화"),
        "Reset timer": Translations(ja: "タイマーをリセット", fr: "Réinitialiser le minuteur", es: "Reiniciar temporizador", ko: "타이머 초기화"),
        "Resets soon": Translations(ja: "まもなくリセット", fr: "Réinit. imminente", es: "Reinicio pronto", ko: "곧 초기화"),
        "Resume": Translations(ja: "再開", fr: "Reprendre", es: "Reanudar", ko: "재개"),
        "Retry": Translations(ja: "再試行", fr: "Réessayer", es: "Reintentar", ko: "재시도"),
        "Right Edge": Translations(ja: "画面右端", fr: "Bord droit", es: "Borde derecho", ko: "화면 오른쪽"),
        "Right-Click": Translations(ja: "右クリック", fr: "Clic droit", es: "Clic derecho", ko: "우클릭"),
        "Right-click Tokenisle for a quick menu too. Global shortcuts are off in Settings › General; turn them back on anytime.": Translations(ja: "Tokenisle を右クリックしてもメニューが開きます。グローバルショートカットはオフになっています。", fr: "Faites un clic droit sur Tokenisle pour le menu. Raccourcis globaux désactivés.", es: "Haz clic derecho en Tokenisle para abrir el menú. Atajos globales desactivados.", ko: "Tokenisle를 우클릭해도 메뉴를 열 수 있습니다. 전역 단축키는 꺼져 있습니다."),
        "Right-click: menu": Translations(ja: "右クリック: メニュー", fr: "Clic droit : menu", es: "Clic der.: menú", ko: "우클릭: 메뉴"),
        "Right-click: menu · Esc / swipe up: collapse": Translations(ja: "右クリック: メニュー · Esc / 上スワイプ: 閉じる", fr: "Clic droit : menu · Échap / haut : réduire", es: "Clic der.: menú · Esc / arriba: contraer", ko: "우클릭: 메뉴 · Esc / 위로 쓸기: 접기"),
        "Ring and buttons": Translations(ja: "リングとボタン", fr: "Anneau et boutons", es: "Anillo y botones", ko: "링 및 버튼"),
        "Run claude to sign in": Translations(ja: "claude でログイン", fr: "Lancez claude", es: "Ejecuta claude", ko: "claude로 로그인"),
        "Same as the other shortcut — not active": Translations(ja: "もう一方のショートカットと重複（無効）", fr: "Identique à l’autre raccourci (inactif)", es: "Igual al otro atajo (inactivo)", ko: "다른 단축키와 중복됨(비활성)"),
        "Saturation and brightness": Translations(ja: "彩度と明度", fr: "Saturation et luminosité", es: "Saturación y brillo", ko: "채도 및 명도"),
        "Save": Translations(ja: "保存", fr: "Enregistrer", es: "Guardar", ko: "저장"),
        "Screen-Edge Panel": Translations(ja: "画面端マグネットパネル", fr: "Panneau latéral magnétique", es: "Panel lateral magnético", ko: "화면 가장자리 패널"),
        "See how it works": Translations(ja: "デモを見る", fr: "Voir la démo", es: "Ver cómo funciona", ko: "동작 데모 보기"),
        "Send System Notification (Skipped When Card Shows)": Translations(ja: "終了時にシステム通知を送信（カード表示時は省略）", fr: "Notification système (ignorée si la carte s’affiche)", es: "Notificación del sistema (se omite si sale la tarjeta)", ko: "종료 시 시스템 알림 전송(카드 표시 시 생략)"),
        "Settings…": Translations(ja: "設定…", fr: "Réglages…", es: "Ajustes…", ko: "설정…"),
        "Short Break": Translations(ja: "小休憩", fr: "Pause courte", es: "Descanso corto", ko: "짧은 휴식"),
        "Show / Hide Tokenisle": Translations(ja: "Tokenisle を表示 / 非表示", fr: "Afficher / masquer Tokenisle", es: "Mostrar / ocultar Tokenisle", ko: "Tokenisle 표시 / 숨기기"),
        "Show Completion Card When a Phase Ends": Translations(ja: "フェーズ終了時に完了カードを表示", fr: "Afficher la carte de fin de phase", es: "Mostrar tarjeta al terminar fase", ko: "단계 종료 시 완료 카드 표시"),
        "Show Guide…": Translations(ja: "ガイドを表示…", fr: "Afficher le guide…", es: "Ver guía…", ko: "가이드 보기…"),
        "Show Usage As": Translations(ja: "使用量の表示", fr: "Afficher l’usage en", es: "Mostrar uso como", ko: "사용량 표시 방식"),
        "Show and poll this platform": Translations(ja: "このプラットフォームを表示して定期更新", fr: "Afficher et actualiser cette plateforme", es: "Mostrar y actualizar esta plataforma", ko: "이 플랫폼 표시 및 주기적 갱신"),
        "Side Bubble During Media or Camera": Translations(ja: "音楽/カメラ時は常に横バブル", fr: "Bulle latérale si média ou caméra", es: "Burbuja lateral con música o cámara", ko: "음악/카메라 사용 시 항상 측면 버블"),
        "Side Glass Dock": Translations(ja: "サイドガラスドック", fr: "Dock latéral en verre", es: "Dock lateral de cristal", ko: "사이드 글래스 독"),
        "Sign in to ChatGPT app": Translations(ja: "ChatGPT アプリでログイン", fr: "Connectez-vous à ChatGPT", es: "Inicia sesión en ChatGPT", ko: "ChatGPT 앱에서 로그인"),
        "Sign in to Gemini": Translations(ja: "Gemini にログイン", fr: "Connexion à Gemini", es: "Iniciar sesión en Gemini", ko: "Gemini 로그인"),
        "Sign in to Muse": Translations(ja: "Muse にログイン", fr: "Connexion à Muse", es: "Iniciar sesión en Muse", ko: "Muse 로그인"),
        "Sign in with agy": Translations(ja: "agy でログイン", fr: "Connexion via agy", es: "Iniciar con agy", ko: "agy로 로그인"),
        "Sign-in expired": Translations(ja: "ログイン期限切れ", fr: "Session expirée", es: "Sesión caducada", ko: "로그인 만료됨"),
        "Skip to Next Phase": Translations(ja: "次のフェーズへスキップ", fr: "Passer à la phase suivante", es: "Saltar a la siguiente fase", ko: "다음 단계로 건너뛰기"),
        "Skip to next phase": Translations(ja: "次のフェーズへ", fr: "Phase suivante", es: "Siguiente fase", ko: "다음 단계로"),
        "Sounds & Notifications": Translations(ja: "サウンドと通知", fr: "Sons et notifications", es: "Sonidos y notificaciones", ko: "소리 및 알림"),
        "Start": Translations(ja: "開始", fr: "Démarrer", es: "Iniciar", ko: "시작"),
        "Start ": Translations(ja: "開始: ", fr: "Démarrer ", es: "Iniciar ", ko: "시작: "),
        "Start / Pause": Translations(ja: "開始 / 一時停止", fr: "Démarrer / Pause", es: "Iniciar / Pausar", ko: "시작 / 일시정지"),
        "Start Short Break": Translations(ja: "小休憩を開始", fr: "Lancer la pause courte", es: "Iniciar descanso corto", ko: "짧은 휴식 시작"),
        "Start or pause from the dashboard": Translations(ja: "パネルから開始 / 一時停止", fr: "Démarrer ou mettre en pause", es: "Iniciar o pausar en el panel", ko: "대시보드에서 시작 / 일시정지"),
        "Start/Pause": Translations(ja: "開始/停止", fr: "Marche/Pause", es: "Iniciar/Pausar", ko: "시작/정지"),
        "Stopwatch": Translations(ja: "ストップウォッチ", fr: "Chronomètre", es: "Cronómetro", ko: "스톱워치"),
        "Stopwatch Cycle": Translations(ja: "ストップウォッチ1周", fr: "Cycle du chronomètre", es: "Ciclo del cronómetro", ko: "스톱워치 1바퀴"),
        "Strip Width": Translations(ja: "バーの太さ", fr: "Largeur de barre", es: "Grosor de barra", ko: "막대 두께"),
        "Study": Translations(ja: "学習", fr: "Étude", es: "Estudio", ko: "학습"),
        "Study History": Translations(ja: "学習履歴", fr: "Historique d’étude", es: "Historial de estudio", ko: "학습 기록"),
        "Study History…": Translations(ja: "学習履歴…", fr: "Historique d’étude…", es: "Historial de estudio…", ko: "학습 기록…"),
        "Study Tags": Translations(ja: "学習タグ", fr: "Étiquettes", es: "Etiquetas", ko: "학습 태그"),
        "Study Timer": Translations(ja: "学習タイマー", fr: "Minuteur d’étude", es: "Temporizador", ko: "학습 타이머"),
        "Study Timer + AI Usage": Translations(ja: "学習タイマー + AI使用量", fr: "Minuteur + Usage IA", es: "Temporizador + Uso IA", ko: "학습 타이머 + AI 사용량"),
        "Study Timer Only": Translations(ja: "学習タイマーのみ", fr: "Minuteur uniquement", es: "Solo temporizador", ko: "학습 타이머만"),
        "Study Timer is off. Turn it on to use these settings.": Translations(ja: "学習タイマーはオフです。設定を使うにはオンにしてください。", fr: "Le minuteur est désactivé. Activez-le pour modifier ces réglages.", es: "El temporizador está desactivado. Actívalo para usar estos ajustes.", ko: "학습 타이머가 꺼져 있습니다. 설정을 쓰려면 켜세요."),
        "Style": Translations(ja: "スタイル", fr: "Style", es: "Estilo", ko: "형태"),
        "Supports study timers & live AI usage tracking; quotas are only read if you opt in.": Translations(ja: "学習タイマーとリアルタイムAI使用量管理に対応。AI使用量は選択した場合のみ取得します。", fr: "Minuteurs d’étude et suivi IA en direct (sur activation uniquement).", es: "Temporizadores y seguimiento IA en vivo (solo si lo activas).", ko: "학습 타이머와 실시간 AI 사용량 추적을 지원합니다(선택 시에만 조회)."),
        "Swipe Up": Translations(ja: "上スワイプ", fr: "Balayer haut", es: "Deslizar arriba", ko: "위로 쓸기"),
        "Switch or manage study tags": Translations(ja: "学習タグを切り替え・管理", fr: "Changer ou gérer les étiquettes", es: "Cambiar o gestionar etiquetas", ko: "학습 태그 전환 및 관리"),
        "System": Translations(ja: "システム設定に従う", fr: "Système", es: "Sistema", ko: "시스템 설정"),
        "Tag name": Translations(ja: "タグ名", fr: "Nom de l’étiquette", es: "Nombre de etiqueta", ko: "태그 이름"),
        "Taken by macOS or another app — not active": Translations(ja: "macOS または他アプリで使用中（無効）", fr: "Déjà utilisé par macOS ou une app (inactif)", es: "En uso por macOS u otra app (inactivo)", ko: "macOS 또는 다른 앱에서 사용 중(비활성)"),
        "Tap": Translations(ja: "タップ", fr: "Toucher", es: "Tocar", ko: "탭"),
        "The Tokenisle icon at the top right opens the dashboard.": Translations(ja: "右上の Tokenisle アイコンからパネルを開けます。", fr: "L’icône Tokenisle en haut à droite ouvre le panneau.", es: "El icono de Tokenisle arriba a la derecha abre el panel.", ko: "오른쪽 상단 Tokenisle 아이콘을 누르면 대시보드가 열립니다."),
        "The blue strip expands into the dashboard and tucks away when you leave.": Translations(ja: "青いバーにホバーするとパネルが開き、離れると自動で戻ります。", fr: "La barre bleue se déploie en panneau et se rétracte ensuite.", es: "La barra azul se despliega en panel y se oculta al salir.", ko: "파란 막대에 마우스를 올리면 패널이 열리고 벗어나면 다시 들어갑니다."),
        "The pill shows your highest-usage platform and turns yellow, then red, as you approach the limit.": Translations(ja: "ピルには最も使用率が高いプラットフォームが表示され、上限に近づくと黄・赤に変化します。", fr: "La pilule affiche la plateforme la plus utilisée et passe au jaune puis au rouge.", es: "La píldora muestra la plataforma con más uso y cambia a amarillo y rojo.", ko: "알약 바에 가장 사용량이 높은 플랫폼이 표시되며 한도 근접 시 노랑/빨강으로 변합니다."),
        "These gestures aren’t shown on Tokenisle, but they always work. On a touchscreen, press and hold to right-click.": Translations(ja: "これらのジェスチャーは常に有効です。タッチ画面では長押しが右クリックになります。", fr: "Ces gestes fonctionnent toujours. Sur écran tactile, maintenez pour le clic droit.", es: "Estos gestos siempre están activos. En pantalla táctil, mantén pulsado para clic derecho.", ko: "이 제스처들은 항상 동작합니다. 터치스크린에서는 길게 누르기가 우클릭입니다."),
        "Three things to know": Translations(ja: "3つの基本操作", fr: "Trois points clés", es: "Tres cosas clave", ko: "세 가지 핵심 기능"),
        "Time until quota resets": Translations(ja: "クォータリセットまでの残り時間", fr: "Temps avant réinitialisation", es: "Tiempo hasta el reinicio", ko: "할당량 초기화까지 남은 시간"),
        "Timer": Translations(ja: "タイマー", fr: "Minuteur", es: "Temporizador", ko: "타이머"),
        "Today": Translations(ja: "今日", fr: "Aujourd’hui", es: "Hoy", ko: "오늘"),
        "Today 50m · 2 sessions · Next: Short Break 5m": Translations(ja: "今日 50分 · 2回 · 次: 小休憩 5分", fr: "Aujourd’hui 50m · 2 sess. · Suiv. : Pause 5m", es: "Hoy 50m · 2 ses. · Sig.: Descanso 5m", ko: "오늘 50분 · 2세션 · 다음: 짧은 휴식 5분"),
        "Top": Translations(ja: "上", fr: "Haut", es: "Arriba", ko: "위"),
        "Turn On": Translations(ja: "オンにする", fr: "Activer", es: "Activar", ko: "켜기"),
        "Turning a platform off hides it from the island and menu bar and stops polling it. At least one platform stays on while AI Usage Monitor is on.": Translations(ja: "オフにするとアイランドやメニューバーから隠れ、更新を停止します（最低1つはオン）。", fr: "Désactiver une plateforme la masque et arrête son suivi (au moins une reste active).", es: "Desactivar una plataforma la oculta y detiene su sondeo (al menos una queda activa).", ko: "플랫폼을 끄면 아일랜드와 메뉴 막대에서 숨겨지고 갱신이 중지됩니다(최소 1개 유지)."),
        "Two things to know": Translations(ja: "2つの基本操作", fr: "Deux points clés", es: "Dos cosas clave", ko: "두 가지 핵심 기능"),
        "Type a custom duration, e.g. 1.5 or 1:30": Translations(ja: "時間を入力（例: 1.5 または 1:30）", fr: "Saisissez une durée (ex. 1.5 ou 1:30)", es: "Escribe una duración (ej. 1.5 o 1:30)", ko: "원하는 시간 입력 (예: 1.5 또는 1:30)"),
        "Unpin panel": Translations(ja: "固定を解除", fr: "Détacher le panneau", es: "Desfijar panel", ko: "패널 고정 해제"),
        "Used %": Translations(ja: "使用率 %", fr: "% utilisé", es: "% usado", ko: "사용 비율 %"),
        "Vertical Position": Translations(ja: "垂直位置", fr: "Position verticale", es: "Posición vertical", ko: "수직 위치"),
        "View study history and stats": Translations(ja: "学習履歴と統計を見る", fr: "Voir l’historique et les stats", es: "Ver historial y estadísticas", ko: "학습 기록 및 통계 보기"),
        "Visibility & Behavior": Translations(ja: "表示と動作", fr: "Visibilité et comportement", es: "Visibilidad y comportamiento", ko: "표시 및 동작"),
        "Waiting for browser…": Translations(ja: "ブラウザ認証待ち…", fr: "En attente du navigateur…", es: "Esperando al navegador…", ko: "브라우저 인증 대기 중…"),
        "Waiting for sign-in…": Translations(ja: "サインイン待ち…", fr: "En attente de connexion…", es: "Esperando inicio de sesión…", ko: "로그인 대기 중…"),
        "Warn": Translations(ja: "警告", fr: "Alerte", es: "Aviso", ko: "주의"),
        "Weekly (7d) usage for Claude/GPT models in Antigravity": Translations(ja: "Antigravity 内の Claude/GPT モデルの週間使用量（7日間）", fr: "Usage hebdomadaire (7 j) des modèles Claude/GPT sur Antigravity", es: "Uso semanal (7 d) de modelos Claude/GPT en Antigravity", ko: "Antigravity 내 Claude/GPT 모델 주간 사용량(7일)"),
        "Welcome Guide": Translations(ja: "ようこそガイド", fr: "Guide de bienvenue", es: "Guía de bienvenida", ko: "환영 가이드"),
        "Welcome to Tokenisle": Translations(ja: "Tokenisle へようこそ", fr: "Bienvenue dans Tokenisle", es: "Bienvenido a Tokenisle", ko: "Tokenisle에 오신 것을 환영합니다"),
        "When a phase ends, this card appears from Tokenisle so you can start the next phase right away. It auto-dismisses after about 20s and skips duplicate system notifications.": Translations(ja: "フェーズ終了時に Tokenisle からこのカードが降りてすぐ次を開始できます（約20秒で自動終了・通知重複なし）。", fr: "À la fin d’une phase, cette carte s’affiche pour lancer la suivante (disparaît après ~20 s).", es: "Al terminar una fase, aparece esta tarjeta para iniciar la siguiente (se cierra tras ~20 s).", ko: "단계가 끝나면 Tokenisle에서 이 카드가 내려와 바로 다음 단계를 시작할 수 있습니다."),
        "When any connected platform crosses its warning or critical threshold, both its card and the menu bar badge alert.": Translations(ja: "いずれかのプラットフォームが警告・危険しきい値に達すると、カードとメニューバーに色がつきます。", fr: "Si une plateforme dépasse le seuil, sa carte et l’icône du menu changent de couleur.", es: "Cuando una plataforma supera el umbral, tanto su tarjeta como el icono cambian de color.", ko: "연결된 플랫폼이 임계값을 넘으면 카드와 메뉴 막대 배지가 함께 알림 색으로 바뀝니다."),
        "When enabled, hovering over Tokenisle for about 0.25s opens the compact card, and it closes about 0.4s after the pointer leaves. When off, click to open.": Translations(ja: "有効時、約0.25秒のホバーでミニカードが開き、離れて約0.4秒で閉じます。オフ時はクリックで開きます。", fr: "Activé, survolez ~0,25 s pour ouvrir et quittez ~0,4 s pour fermer. Sinon, cliquez.", es: "Al activarlo, pasa el cursor ~0,25 s para abrir y sal ~0,4 s para cerrar.", ko: "켜면 약 0.25초 호버 시 미니 카드가 열리고, 벗어나면 약 0.4초 후 닫힙니다."),
        "Where should Tokenisle appear?": Translations(ja: "Tokenisle をどこに表示しますか？", fr: "Où afficher Tokenisle ?", es: "¿Dónde mostrar Tokenisle?", ko: "Tokenisle를 어디에 표시할까요?"),
        "Works in any app. You can change the shortcut in Settings › General.": Translations(ja: "どのアプリからでも使えます。ショートカットは 設定 › 一般 で変更できます。", fr: "Fonctionne dans toute app. Modifiable dans Réglages › Général.", es: "Funciona en cualquier app. Cámbialo en Ajustes › General.", ko: "모든 앱에서 동작합니다. 단축키는 설정 › 일반에서 변경할 수 있습니다."),
        "agy CLI not found on this Mac. Install Antigravity (agy CLI) or open Antigravity first.": Translations(ja: "この Mac に agy CLI が見つかりません。Antigravity をインストールまたは起動してください。", fr: "CLI agy introuvable. Installez ou ouvrez Antigravity d’abord.", es: "No se encontró agy CLI. Instala o abre Antigravity primero.", ko: "이 Mac에서 agy CLI를 찾을 수 없습니다. Antigravity를 설치하거나 실행하세요."),
        "just now": Translations(ja: "たった今", fr: "à l’instant", es: "ahora mismo", ko: "방금 전"),
        "min": Translations(ja: "分", fr: "min", es: "min", ko: "분"),
        "sec": Translations(ja: "秒", fr: "s", es: "s", ko: "초"),
        "resets soon": Translations(ja: "まもなくリセット", fr: "réinit. imminente", es: "reinicio pronto", ko: "곧 초기화"),
        "show/hide": Translations(ja: "表示/非表示", fr: "afficher/masquer", es: "mostrar/ocultar", ko: "표시/숨기기"),
        "soon": Translations(ja: "まもなく", fr: "bientôt", es: "pronto", ko: "곧"),
        "start / pause": Translations(ja: "開始 / 一時停止", fr: "démarrer / pause", es: "iniciar / pausar", ko: "시작 / 일시정지"),
        "start/pause": Translations(ja: "開始/停止", fr: "marche/pause", es: "iniciar/pausar", ko: "시작/정지"),
        "• Antigravity: Detects a running Antigravity app or the local agy CLI.": Translations(ja: "• Antigravity: 起動中の Antigravity または agy CLI を自動検出します。", fr: "• Antigravity : détecte l’app Antigravity ou le CLI agy local.", es: "• Antigravity: detecta la app Antigravity o el CLI agy local.", ko: "• Antigravity: 실행 중인 Antigravity 앱 또는 로컬 agy CLI를 자동 감지합니다."),
        "• ChatGPT: Reads local ~/.codex/auth.json credentials (read-only) and queries the official 5h / 7d quota.": Translations(ja: "• ChatGPT: ローカルの ~/.codex/auth.json を読み取り専用で確認し、公式 5h / 7d クォータを取得します。", fr: "• ChatGPT : lit ~/.codex/auth.json (lecture seule) pour le quota officiel 5 h / 7 j.", es: "• ChatGPT: lee ~/.codex/auth.json (solo lectura) y consulta la cuota oficial 5 h / 7 d.", ko: "• ChatGPT: 로컬 ~/.codex/auth.json을 읽기 전용으로 읽어 공식 5시간/7일 할당량을 조회합니다."),
        "• Claude: Reads local Claude Code credentials from Keychain.": Translations(ja: "• Claude: キーチェーンからローカルの Claude Code 認証情報を読み取ります。", fr: "• Claude : lit les identifiants Claude Code locaux depuis le Trousseau.", es: "• Claude: lee las credenciales locales de Claude Code desde el Llavero.", ko: "• Claude: 키체인에서 로컬 Claude Code 인증 정보를 읽습니다."),
        "• Gemini: Signs in once to gemini.google.com/usage in the built-in window.": Translations(ja: "• Gemini: 内蔵ウィンドウで gemini.google.com/usage に一度サインインします。", fr: "• Gemini : connectez-vous une fois à gemini.google.com/usage dans la fenêtre intégrée.", es: "• Gemini: inicia sesión una vez en gemini.google.com/usage en la ventana integrada.", ko: "• Gemini: 내장 창에서 gemini.google.com/usage에 한 번 로그인합니다."),
        "• Muse: Signs in once to muse.ai in the built-in window and reads the weekly quota in Settings › General.": Translations(ja: "• Muse: 内蔵ウィンドウで muse.ai に一度サインインし、週間クォータを読み取ります。", fr: "• Muse : connectez-vous une fois à muse.ai pour lire le quota hebdomadaire.", es: "• Muse: inicia sesión una vez en muse.ai para leer la cuota semanal.", ko: "• Muse: 내장 창에서 muse.ai에 한 번 로그인하여 주간 할당량을 읽습니다."),
        "↻": Translations(ja: "↻", fr: "↻", es: "↻", ko: "↻"),
        "Match Appearance": Translations(ja: "外観に合わせる", fr: "Suivre l’apparence", es: "Seguir apariencia", ko: "모양 따라가기"),
        "Appearance: light, dark or match the app": Translations(ja: "外観：ライト／ダーク／アプリに合わせる", fr: "Apparence : clair, sombre ou comme l’app", es: "Apariencia: clara, oscura o como la app", ko: "모양: 라이트, 다크 또는 앱 따라가기"),
        "Tucked Look": Translations(ja: "収納時の見た目", fr: "Aspect une fois rangé", es: "Aspecto al ocultarse", ko: "숨겼을 때 모양"),
        "Strip Color": Translations(ja: "バーの色", fr: "Couleur de la barre", es: "Color de la barra", ko: "막대 색상"),
        "Thickness": Translations(ja: "太さ", fr: "Épaisseur", es: "Grosor", ko: "두께"),
        "Length": Translations(ja: "長さ", fr: "Longueur", es: "Longitud", ko: "길이"),
        "Opacity": Translations(ja: "不透明度", fr: "Opacité", es: "Opacidad", ko: "불투명도"),
        "Normal": Translations(ja: "通常", fr: "Normal", es: "Normal", ko: "평소"),
        "With an Alert": Translations(ja: "警告あり", fr: "Avec alerte", es: "Con alerta", ko: "경고 있을 때"),
        "Hairline": Translations(ja: "細線", fr: "Filet", es: "Línea fina", ko: "가는 선"),
        "Neutral": Translations(ja: "ニュートラル", fr: "Neutre", es: "Neutro", ko: "중립 회색"),
        "Off": Translations(ja: "オフ", fr: "Désactivé", es: "Desactivado", ko: "끔"),
        "Critical Only": Translations(ja: "残りわずかの時だけ", fr: "Critiques uniquement", es: "Solo críticas", ko: "거의 소진될 때만"),
        "Warnings and Critical": Translations(ja: "警告と残りわずか", fr: "Avertissements et critiques", es: "Avisos y críticas", ko: "경고와 거의 소진"),
        "Alerts on the Strip": Translations(ja: "バーの警告", fr: "Alertes sur la barre", es: "Alertas en la barra", ko: "바 경고"),
        "Whether the strip turns orange or red as usage runs low. The dock itself always shows alerts.": Translations(ja: "使用量が残り少なくなったとき、バーをオレンジや赤にするかどうか。ドック自体には常に警告が表示されます。", fr: "Si la barre devient orange ou rouge quand l’utilisation s’épuise. Le dock affiche toujours les alertes.", es: "Si la barra se vuelve naranja o roja cuando queda poco uso. El dock siempre muestra las alertas.", ko: "사용량이 줄어들 때 바를 주황색이나 빨간색으로 바꿀지 정합니다. 독에는 항상 경고가 표시됩니다."),
        "Light Background": Translations(ja: "明るい背景", fr: "Fond clair", es: "Fondo claro", ko: "밝은 배경"),
        "Dark Background": Translations(ja: "暗い背景", fr: "Fond sombre", es: "Fondo oscuro", ko: "어두운 배경"),
        "Warnings show in orange and critical alerts in red; touch the strip to slide the dock out.": Translations(ja: "警告はオレンジ、残りわずかは赤で表示されます。バーに触れるとドックが出てきます。", fr: "Les avertissements s’affichent en orange et les alertes critiques en rouge ; touchez la barre pour faire sortir le dock.", es: "Los avisos se ven en naranja y las alertas críticas en rojo; toca la barra para sacar el dock.", ko: "경고는 주황색, 거의 소진은 빨간색으로 표시됩니다. 바에 닿으면 독이 나옵니다."),
        "The strip shows no alerts (the dock still does); touch the strip to slide the dock out.": Translations(ja: "バーには警告を表示しません（ドックには表示されます）。バーに触れるとドックが出てきます。", fr: "La barre n’affiche pas d’alertes (le dock, si) ; touchez la barre pour faire sortir le dock.", es: "La barra no muestra alertas (el dock sí); toca la barra para sacar el dock.", ko: "바에는 경고를 표시하지 않습니다(독에는 표시됩니다). 바에 닿으면 독이 나옵니다."),
        "Tucked away, it leaves a thin strip. Touch the strip to slide the dock back out.": Translations(ja: "隠れている間は細いバーだけが残ります。バーに触れると再び表示されます。", fr: "Rangé, il laisse une fine barre. Touchez la barre pour faire revenir le dock.", es: "Oculto, deja una barra fina. Toca la barra para que el dock vuelva a salir.", ko: "숨겨지면 얇은 바만 남습니다. 바에 닿으면 독이 다시 나옵니다."),
        "Fine-tune the color right here": Translations(ja: "ここで色を細かく調整", fr: "Ajuster la couleur ici même", es: "Ajusta el color aquí mismo", ko: "여기서 바로 색상 조정"),
        "Claude Code's status line last handed over usage: ": Translations(ja: "Claude Code のステータスラインが最後に使用量を渡した時刻：", fr: "Dernière transmission par la barre d’état de Claude Code : ", es: "Última entrega de uso de la barra de estado de Claude Code: ", ko: "Claude Code 상태 줄이 마지막으로 사용량을 넘긴 시각: "),
        "Set up; it takes effect after Claude Code replies once in Terminal.": Translations(ja: "設定済みです。ターミナルで Claude Code が一度返答すると有効になります。", fr: "Configuré ; effectif dès que Claude Code répond une fois dans le Terminal.", es: "Configurado; funciona en cuanto Claude Code responda una vez en Terminal.", ko: "설정됨. 터미널에서 Claude Code가 한 번 답하면 적용됩니다."),
        "Not connected to Claude Code's status line.": Translations(ja: "Claude Code のステータスラインに未接続です。", fr: "Non connecté à la barre d’état de Claude Code.", es: "No conectado a la barra de estado de Claude Code.", ko: "Claude Code 상태 줄에 연결되지 않았습니다."),
        "Copied": Translations(ja: "コピーしました", fr: "Copié", es: "Copiado", ko: "복사됨"),
        "Copy Setup": Translations(ja: "設定をコピー", fr: "Copier la config", es: "Copiar ajuste", ko: "설정 복사"),
        "Prepare the helper script and copy the statusLine setting": Translations(ja: "補助スクリプトを用意し、statusLine の設定をコピーします", fr: "Préparer le script d’aide et copier le réglage statusLine", es: "Prepara el script auxiliar y copia el ajuste statusLine", ko: "도우미 스크립트를 준비하고 statusLine 설정을 복사합니다"),
        "While you use Claude Code in Terminal, it hands its usage straight to Tokenisle: no request to Anthropic, so no \"too many requests\". Only the 5-hour and 7-day percentages are passed, never tokens or conversation content. The Claude desktop app does not run status lines; then the usual way is used.": Translations(ja: "ターミナルで Claude Code を使っている間は、使用量が Tokenisle に直接渡されます。Anthropic へのリクエストは不要なので「リクエスト過多」になりません。渡すのは 5 時間と 7 日の使用率だけで、トークンや会話内容は含みません。Claude デスクトップアプリはステータスラインを実行しないため、その間は従来の方法で読み取ります。", fr: "Quand vous utilisez Claude Code dans le Terminal, il transmet son utilisation directement à Tokenisle : aucune requête à Anthropic, donc plus de « trop de requêtes ». Seuls les pourcentages sur 5 heures et 7 jours sont transmis, jamais de jetons ni de conversation. L’app de bureau Claude n’exécute pas de barre d’état ; la méthode habituelle est alors utilisée.", es: "Mientras usas Claude Code en Terminal, entrega su uso directamente a Tokenisle: sin solicitudes a Anthropic, así que no hay «demasiadas solicitudes». Solo se pasan los porcentajes de 5 horas y 7 días, nunca tokens ni conversaciones. La app de escritorio de Claude no ejecuta barras de estado; entonces se usa el método habitual.", ko: "터미널에서 Claude Code를 쓰는 동안 사용량이 Tokenisle로 바로 넘어옵니다. Anthropic에 요청하지 않으므로 '요청이 너무 많음'이 생기지 않습니다. 5시간·7일 사용률만 넘기며 토큰이나 대화 내용은 포함하지 않습니다. Claude 데스크톱 앱은 상태 줄을 실행하지 않으므로 그때는 기존 방식으로 읽습니다."),
        "Copied. Open ~/.claude/settings.json and replace the \"statusLine\" entry with it (or add it inside the outer braces). Your status line keeps looking the same.": Translations(ja: "コピーしました。~/.claude/settings.json を開き、\"statusLine\" の項目をこれに置き換えてください（無ければ一番外側の波括弧の中に追加）。ステータスラインの見た目は変わりません。", fr: "Copié. Ouvrez ~/.claude/settings.json et remplacez l’entrée \"statusLine\" par celle-ci (ou ajoutez-la dans les accolades extérieures). Votre barre d’état reste identique.", es: "Copiado. Abre ~/.claude/settings.json y sustituye la entrada \"statusLine\" por esta (o añádela dentro de las llaves exteriores). Tu barra de estado se verá igual.", ko: "복사했습니다. ~/.claude/settings.json을 열고 \"statusLine\" 항목을 이것으로 바꾸세요(없으면 가장 바깥 중괄호 안에 추가). 상태 줄 모양은 그대로입니다."),
        "Could not write the helper script; check Tokenisle's folder permissions.": Translations(ja: "補助スクリプトを書き込めませんでした。Tokenisle のフォルダの権限を確認してください。", fr: "Impossible d’écrire le script d’aide ; vérifiez les autorisations du dossier de Tokenisle.", es: "No se pudo escribir el script auxiliar; revisa los permisos de la carpeta de Tokenisle.", ko: "도우미 스크립트를 쓸 수 없습니다. Tokenisle 폴더 권한을 확인하세요."),
        "Glass Handle": Translations(ja: "ガラスのハンドル", fr: "Poignée en verre", es: "Asa de cristal", ko: "유리 핸들"),
        "Usage Segments": Translations(ja: "使用量セグメント", fr: "Segments d’utilisation", es: "Segmentos de uso", ko: "사용량 구간"),
        "Edge Glow": Translations(ja: "エッジの光", fr: "Halo de bord", es: "Brillo de borde", ko: "가장자리 빛"),
        "Classic Bar": Translations(ja: "クラシックバー", fr: "Barre classique", es: "Barra clásica", ko: "클래식 막대"),
        "Theme Color": Translations(ja: "テーマカラー", fr: "Couleur du thème", es: "Color del tema", ko: "테마 색상"),
        "Slim": Translations(ja: "細", fr: "Fin", es: "Fino", ko: "얇게"),
        "Regular": Translations(ja: "標準", fr: "Standard", es: "Normal", ko: "보통"),
        "Bold": Translations(ja: "太", fr: "Épais", es: "Grueso", ko: "굵게"),
        "Short": Translations(ja: "短", fr: "Court", es: "Corta", ko: "짧게"),
        "Medium": Translations(ja: "中", fr: "Moyen", es: "Media", ko: "중간"),
        "Long": Translations(ja: "長", fr: "Long", es: "Larga", ko: "길게"),
        "Rate limited, retrying later": Translations(ja: "リクエストが多すぎます。後で自動で再試行します", fr: "Trop de requêtes, nouvel essai plus tard", es: "Demasiadas solicitudes, se reintentará", ko: "요청이 너무 많아 잠시 후 자동 재시도"),
        "Couldn't read usage": Translations(ja: "使用量を読み取れませんでした", fr: "Utilisation illisible pour l’instant", es: "No se pudo leer el uso", ko: "사용량을 읽지 못함"),
        "Last known ": Translations(ja: "前回の値 ", fr: "Dernière valeur ", es: "Último dato ", ko: "마지막 값 "),
        "Reset view (or double-click the chart)": Translations(ja: "視点をリセット（グラフをダブルクリックでも可）", fr: "Réinitialiser la vue (ou double-cliquez sur le graphique)", es: "Restablecer la vista (o doble clic en el gráfico)", ko: "기본 시점으로 (차트를 더블클릭해도 됨)"),
        "Last 26 weeks · one tower per day · drag to turn, pinch to zoom, double-click to reset": Translations(ja: "直近 26 週 · 1 本が 1 日 · ドラッグで回転、ピンチでズーム、ダブルクリックで戻す", fr: "26 dernières semaines · une tour par jour · glissez pour tourner, pincez pour zoomer, double-cliquez pour revenir", es: "Últimas 26 semanas · una torre por día · arrastra para girar, pellizca para ampliar, doble clic para restablecer", ko: "최근 26주 · 막대 하나가 하루 · 드래그로 회전, 핀치로 확대, 더블클릭으로 원위치"),
        "hr": Translations(ja: "時間", fr: "h", es: "h", ko: "시간"),
        "Set with Wheels…": Translations(ja: "ホイールで設定…", fr: "Régler avec les molettes…", es: "Ajustar con las ruedas…", ko: "휠로 설정…"),
        "Click to use · drag to reorder · drag up or down out of the row to remove · right-click for more": Translations(ja: "クリックで使用・ドラッグで並べ替え・上下にドラッグして削除・右クリックでその他", fr: "Clic pour utiliser · glisser pour réordonner · glisser vers le haut ou le bas pour retirer · clic droit pour plus", es: "Clic para usar · arrastra para reordenar · arrastra arriba o abajo para quitar · clic derecho para más", ko: "클릭해 사용 · 드래그해 순서 변경 · 위아래로 끌어내 삭제 · 우클릭으로 더 보기"),
        "Add a quick length (up to 5)": Translations(ja: "クイック時間を追加（最大 5 個）", fr: "Ajouter une durée rapide (5 max.)", es: "Añadir duración rápida (máx. 5)", ko: "빠른 시간 추가 (최대 5개)"),
        "Add Quick Length": Translations(ja: "クイック時間を追加", fr: "Ajouter une durée rapide", es: "Añadir duración rápida", ko: "빠른 시간 추가"),
        "Restore Default Quick Lengths": Translations(ja: "クイック時間をデフォルトに戻す", fr: "Rétablir les durées rapides par défaut", es: "Restaurar duraciones rápidas predeterminadas", ko: "빠른 시간 기본값으로 복원"),
        "Quick Lengths": Translations(ja: "クイック時間", fr: "Durées rapides", es: "Duraciones rápidas", ko: "빠른 시간"),
        "Restore defaults (25 / 45 / 60 / 100 min)": Translations(ja: "デフォルトに戻す（25 / 45 / 60 / 100 分）", fr: "Rétablir par défaut (25 / 45 / 60 / 100 min)", es: "Restaurar predeterminados (25 / 45 / 60 / 100 min)", ko: "기본값으로 복원 (25 / 45 / 60 / 100분)"),
        "Total Tokens": Translations(ja: "総トークン", fr: "Total de jetons", es: "Tokens totales", ko: "총 토큰"),
        "Cache hit ": Translations(ja: "キャッシュヒット ", fr: "Cache : ", es: "Caché: ", ko: "캐시 적중 "),
        "API equivalent": Translations(ja: "API 換算", fr: "Équivalent API", es: "Equivalente API", ko: "API 환산"),
        "Requests": Translations(ja: "リクエスト", fr: "Requêtes", es: "Solicitudes", ko: "요청"),
        "Active time": Translations(ja: "稼働時間", fr: "Temps actif", es: "Tiempo activo", ko: "활동 시간"),
        "Cache read": Translations(ja: "キャッシュ読取", fr: "Lecture cache", es: "Lectura de caché", ko: "캐시 읽기"),
        "Cache write": Translations(ja: "キャッシュ書込", fr: "Écriture cache", es: "Escritura de caché", ko: "캐시 쓰기"),
        "Live Velocity": Translations(ja: "リアルタイム速度", fr: "Vitesse en direct", es: "Velocidad en vivo", ko: "실시간 속도"),
        "last 5 min": Translations(ja: "直近 5 分", fr: "5 dernières min", es: "últimos 5 min", ko: "최근 5분"),
        "Token Activity": Translations(ja: "トークン活動", fr: "Activité des jetons", es: "Actividad de tokens", ko: "토큰 활동"),
        "Cost": Translations(ja: "コスト", fr: "Coût", es: "Coste", ko: "비용"),
        "Last 26 weeks · one cell per day": Translations(ja: "直近 26 週・1 マス 1 日", fr: "26 dernières semaines · une case par jour", es: "Últimas 26 semanas · una celda por día", ko: "최근 26주 · 한 칸이 하루"),
        "Total tokens": Translations(ja: "総トークン", fr: "Jetons totaux", es: "Tokens totales", ko: "총 토큰"),
        "Total cost": Translations(ja: "総コスト", fr: "Coût total", es: "Coste total", ko: "총 비용"),
        "Active days": Translations(ja: "稼働日数", fr: "Jours actifs", es: "Días activos", ko: "활동 일수"),
        "Current streak": Translations(ja: "連続日数", fr: "Série en cours", es: "Racha actual", ko: "연속 일수"),
        "Peak day": Translations(ja: "最多の日", fr: "Jour record", es: "Día récord", ko: "최고 기록일"),
        "Top model": Translations(ja: "最多モデル", fr: "Modèle principal", es: "Modelo principal", ko: "주요 모델"),
        "Click for details": Translations(ja: "クリックで詳細", fr: "Cliquez pour le détail", es: "Haz clic para ver detalles", ko: "클릭해 자세히 보기"),
        "Show less": Translations(ja: "閉じる", fr: "Afficher moins", es: "Mostrar menos", ko: "접기"),
        "Input (cache hit)": Translations(ja: "入力（キャッシュヒット）", fr: "Entrée (cache atteint)", es: "Entrada (caché acertada)", ko: "입력 (캐시 적중)"),
        "Input (cache miss)": Translations(ja: "入力（キャッシュミス）", fr: "Entrée (hors cache)", es: "Entrada (sin caché)", ko: "입력 (캐시 미적중)"),
        "Date": Translations(ja: "日付", fr: "Date", es: "Fecha", ko: "날짜"),
        "Top tool": Translations(ja: "主なツール", fr: "Outil principal", es: "Herramienta principal", ko: "주요 도구"),
        "Delta": Translations(ja: "増減", fr: "Écart", es: "Cambio", ko: "증감"),
        "Monthly Spend": Translations(ja: "月額支出", fr: "Dépense mensuelle", es: "Gasto mensual", ko: "월 지출"),
        "/ mo": Translations(ja: "/ 月", fr: "/ mois", es: "/ mes", ko: "/ 월"),
        "Usage at API prices": Translations(ja: "API 価格での利用額", fr: "Usage au tarif API", es: "Uso a precios de API", ko: "API 가격 기준 사용량"),
        "value multiple": Translations(ja: "価値倍率", fr: "multiple de valeur", es: "múltiplo de valor", ko: "가치 배수"),
        "Enter each monthly subscription fee (USD) to see how many times over this month's usage at API prices covers it.": Translations(ja: "各サブスクの月額（USD）を入力すると、今月の利用額を API 価格で換算して月額の何倍かを表示します。", fr: "Saisissez chaque abonnement mensuel (USD) pour voir combien de fois l’usage du mois au tarif API le couvre.", es: "Introduce cada cuota mensual (USD) para ver cuántas veces la cubre el uso del mes a precios de API.", ko: "각 구독의 월 요금(USD)을 입력하면 이번 달 사용량을 API 가격으로 환산해 몇 배인지 보여 줍니다."),
        "Yesterday": Translations(ja: "昨日", fr: "Hier", es: "Ayer", ko: "어제"),
        "This Week": Translations(ja: "今週", fr: "Cette semaine", es: "Esta semana", ko: "이번 주"),
        "Token Ledger": Translations(ja: "トークン台帳", fr: "Registre des tokens", es: "Registro de tokens", ko: "토큰 장부"),
        "30 Days": Translations(ja: "30日", fr: "30 jours", es: "30 días", ko: "30일"),
        "This Month": Translations(ja: "今月", fr: "Ce mois-ci", es: "Este mes", ko: "이번 달"),
        "All Time": Translations(ja: "全期間", fr: "Depuis le début", es: "Todo", ko: "전체 기간"),
        "Daily Trend": Translations(ja: "日別の推移", fr: "Tendance quotidienne", es: "Tendencia diaria", ko: "일별 추이"),
        "USD": Translations(ja: "USD", fr: "USD", es: "USD", ko: "USD"),
        "Token Mix": Translations(ja: "トークンの内訳", fr: "Répartition des tokens", es: "Composición de tokens", ko: "토큰 구성"),
        "Sources": Translations(ja: "ソース", fr: "Sources", es: "Fuentes", ko: "소스"),
        "Models": Translations(ja: "モデル", fr: "Modèles", es: "Modelos", ko: "모델"),
        "Subscription Payback (This Month)": Translations(ja: "サブスクの元取り（今月）", fr: "Rentabilité de l'abonnement (ce mois-ci)", es: "Rentabilidad de la suscripción (este mes)", ko: "구독 회수율 (이번 달)"),
        "Enter each monthly subscription fee (USD) to see how many times over this month's API-equivalent usage covers it.": Translations(ja: "月額料金（USD）を入力すると、今月の API 換算額が料金の何倍かを表示します。", fr: "Saisissez chaque abonnement mensuel (USD) pour voir combien de fois l'usage de ce mois, au tarif API, le couvre.", es: "Introduce cada cuota mensual (USD) para ver cuántas veces la cubre el uso de este mes a precio de API.", ko: "월 구독료(USD)를 입력하면 이번 달 API 환산액이 구독료의 몇 배인지 보여 줍니다."),
        "Model Rates (USD per 1M tokens)": Translations(ja: "モデル単価（USD / 100万トークン）", fr: "Tarifs des modèles (USD par million de tokens)", es: "Tarifas de modelos (USD por millón de tokens)", ko: "모델 단가 (USD / 100만 토큰)"),
        "Reading local logs…": Translations(ja: "ローカルの記録を読み込み中…", fr: "Lecture des journaux locaux…", es: "Leyendo registros locales…", ko: "로컬 기록을 읽는 중…"),
        "Updated ": Translations(ja: "更新 ", fr: "Mis à jour ", es: "Actualizado ", ko: "업데이트 "),
        "Rescan": Translations(ja: "再スキャン", fr: "Réanalyser", es: "Volver a escanear", ko: "다시 스캔"),
        "Reads only model names and token counts from the local Claude Code, Codex and Antigravity logs — never conversation content, and nothing is uploaded. Amounts are estimates at public API rates; subscriptions are not billed this way.": Translations(ja: "ローカルの Claude Code・Codex・Antigravity の記録からモデル名とトークン数だけを読み取ります。会話の内容は読まず、何もアップロードしません。金額は公開 API 料金による推定で、サブスクはこの方式で請求されません。", fr: "Ne lit que les noms de modèles et les nombres de tokens des journaux locaux de Claude Code, Codex et Antigravity — jamais le contenu des conversations, et rien n'est envoyé. Les montants sont des estimations au tarif API public ; les abonnements ne sont pas facturés ainsi.", es: "Solo lee nombres de modelos y cantidades de tokens de los registros locales de Claude Code, Codex y Antigravity; nunca el contenido de las conversaciones, y no se sube nada. Los importes son estimaciones a precios públicos de API; las suscripciones no se facturan así.", ko: "로컬 Claude Code, Codex, Antigravity 기록에서 모델 이름과 토큰 수만 읽습니다. 대화 내용은 읽지 않으며 아무것도 업로드하지 않습니다. 금액은 공개 API 요금 기준 추정치이며, 구독은 이 방식으로 청구되지 않습니다."),
        "API Equivalent": Translations(ja: "API 換算", fr: "Équivalent API", es: "Equivalente en API", ko: "API 환산"),
        "Cache Hits": Translations(ja: "キャッシュヒット", fr: "Cache utilisé", es: "Aciertos de caché", ko: "캐시 적중"),
        "Share of prompt tokens read from the cache; higher is cheaper.": Translations(ja: "プロンプトのうちキャッシュから読んだ割合。高いほど安くなります。", fr: "Part des tokens d'entrée lus depuis le cache ; plus c'est haut, moins c'est cher.", es: "Proporción de tokens de entrada leídos de la caché; cuanto más alta, más barato.", ko: "프롬프트 중 캐시에서 읽은 비율입니다. 높을수록 저렴합니다."),
        "Peak ": Translations(ja: "最高 ", fr: "Pic ", es: "Pico ", ko: "최고 "),
        "No token records found yet": Translations(ja: "トークンの記録はまだありません", fr: "Aucun enregistrement de tokens pour l'instant", es: "Aún no hay registros de tokens", ko: "아직 토큰 기록이 없습니다"),
        "Usage shows up here automatically once you have used Claude Code, Codex or Antigravity.": Translations(ja: "Claude Code・Codex・Antigravity を使うと、ここに自動で表示されます。", fr: "L'usage apparaît ici automatiquement dès que vous utilisez Claude Code, Codex ou Antigravity.", es: "El uso aparece aquí automáticamente cuando usas Claude Code, Codex o Antigravity.", ko: "Claude Code, Codex, Antigravity를 사용하면 여기에 자동으로 표시됩니다."),
        "Input": Translations(ja: "入力", fr: "Entrée", es: "Entrada", ko: "입력"),
        "Output": Translations(ja: "出力", fr: "Sortie", es: "Salida", ko: "출력"),
        "Cache Write": Translations(ja: "キャッシュ書込", fr: "Écriture cache", es: "Escritura de caché", ko: "캐시 쓰기"),
        "Cache Read": Translations(ja: "キャッシュ読込", fr: "Lecture cache", es: "Lectura de caché", ko: "캐시 읽기"),
        "Unpriced": Translations(ja: "未設定", fr: "Sans tarif", es: "Sin precio", ko: "가격 없음"),
        "API equivalent ": Translations(ja: "API 換算 ", fr: "Équivalent API ", es: "Equivalente en API ", ko: "API 환산 "),
        "Paid for itself this month 🎉": Translations(ja: "今月はもう元が取れました 🎉", fr: "Déjà rentabilisé ce mois-ci 🎉", es: "Ya se ha amortizado este mes 🎉", ko: "이번 달 이미 본전 🎉"),
        "Not paid off yet this month": Translations(ja: "今月はまだ元が取れていません", fr: "Pas encore rentabilisé ce mois-ci", es: "Aún no se ha amortizado este mes", ko: "이번 달 아직 본전 전"),
        "Fee": Translations(ja: "料金", fr: "Prix", es: "Cuota", ko: "요금"),
        "/mo": Translations(ja: "/月", fr: "/mois", es: "/mes", ko: "/월"),
        "Model": Translations(ja: "モデル", fr: "Modèle", es: "Modelo", ko: "모델"),
        "Write": Translations(ja: "書込", fr: "Écriture", es: "Escritura", ko: "쓰기"),
        "Read": Translations(ja: "読込", fr: "Lecture", es: "Lectura", ko: "읽기"),
        "Restore built-in rate": Translations(ja: "内蔵の単価に戻す", fr: "Rétablir le tarif intégré", es: "Restaurar la tarifa integrada", ko: "기본 단가로 되돌리기"),
        "1 request": Translations(ja: "1 回のリクエスト", fr: "1 requête", es: "1 solicitud", ko: "요청 1회"),
        "Keep Display Awake During Focus": Translations(ja: "集中タイマー中は画面をスリープさせない", fr: "Garder l’écran allumé pendant le focus", es: "Mantener la pantalla encendida durante el enfoque", ko: "집중 중 화면 켜 두기"),
        "While a focus session runs, the display won't go to sleep on its own; that stops when you pause, finish or take a break. The coffee cup on the island card turns this on or off by hand at any time.": Translations(ja: "集中タイマーの実行中は画面が自動でスリープしません。一時停止・終了・休憩に入ると元に戻ります。アイランドのカードにあるコーヒーカップでいつでも手動でオン／オフできます。", fr: "Pendant une session de focus, l’écran ne se met pas en veille de lui-même ; cela cesse dès que vous mettez en pause, terminez ou prenez une pause. La tasse de café de la carte de l’île l’active ou le désactive à la main à tout moment.", es: "Mientras corre una sesión de enfoque, la pantalla no se apaga sola; deja de hacerlo al pausar, terminar o tomar un descanso. La taza de café de la tarjeta de la isla lo activa o desactiva a mano en cualquier momento.", ko: "집중 타이머가 실행되는 동안 화면이 저절로 꺼지지 않습니다. 일시정지하거나 끝내거나 휴식에 들어가면 원래대로 돌아갑니다. 아일랜드 카드의 커피잔으로 언제든 직접 켜고 끌 수 있습니다."),
        "Keep display awake": Translations(ja: "画面をスリープさせない", fr: "Garder l’écran allumé", es: "Mantener la pantalla encendida", ko: "화면 켜 두기"),
        "Keep display awake: on (click to turn off)": Translations(ja: "画面スリープ防止：オン（クリックでオフ）", fr: "Écran toujours allumé : activé (cliquez pour désactiver)", es: "Pantalla siempre encendida: activado (clic para desactivar)", ko: "화면 켜 두기: 켜짐 (클릭해 끄기)"),
        "Kept awake during focus (click to keep it on)": Translations(ja: "集中中のため自動でスリープ防止中（クリックで常にオン）", fr: "Allumé pendant le focus (cliquez pour le garder allumé)", es: "Encendida durante el enfoque (clic para mantenerla siempre)", ko: "집중 중이라 자동으로 켜 둠 (클릭해 계속 켜 두기)"),
        "Display kept awake": Translations(ja: "画面スリープ防止中", fr: "Écran maintenu allumé", es: "Pantalla mantenida encendida", ko: "화면 켜 두는 중"),
        "On": Translations(ja: "オン", fr: "Activé", es: "Activado", ko: "켜짐"),
        "Built-in rates are public API prices as of December 2026. Changes affect these estimates only; ↺ restores the built-in rate. Cache writes are the 5-minute rate; the 1-hour rate scales with it.": Translations(ja: "内蔵単価は 2026 年 12 月時点の公開 API 料金です。変更はこの推定にのみ反映され、↺ で内蔵単価に戻ります。キャッシュ書込は 5 分キャッシュの単価で、1 時間キャッシュは比例して換算します。", fr: "Les tarifs intégrés sont les prix API publics de décembre 2026. Les modifications ne touchent que ces estimations ; ↺ rétablit le tarif intégré. L'écriture cache est le tarif 5 minutes ; le tarif 1 heure suit la même proportion.", es: "Las tarifas integradas son precios públicos de API de diciembre de 2026. Los cambios solo afectan a estas estimaciones; ↺ restaura la tarifa integrada. La escritura de caché es la tarifa de 5 minutos; la de 1 hora se ajusta en proporción.", ko: "기본 단가는 2026년 12월 기준 공개 API 요금입니다. 변경은 이 추정치에만 반영되며, ↺로 기본 단가로 되돌립니다. 캐시 쓰기는 5분 캐시 단가이고, 1시간 캐시는 비율에 맞춰 환산합니다.")
    ]
}
