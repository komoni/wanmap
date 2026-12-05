import Foundation
import CoreLocation
import Observation
import SwiftLocation

/// 現在地の取得（SwiftLocation 6.x 経由。フェーズIで CoreLocation 直叩きから移行）
///
/// 決定済み仕様：
/// - 位置は「勝手に出る」ことが禁止。本人が操作して置いた時だけ表示する。
/// - 「今ここ」の保持は PlanStore 側（isPresence の予定として保存し、2時間で自動消去）。
///   「今ここ」は本人が地図のボタンを押して置いた時だけ動き、位置情報への
///   自動追従はしない（フェーズQレビュー R7 で確定）。ここは現在地の取得だけを担う。
/// - 非表示モード中は取得自体を止める（「今ここ」の取り消しは地図側が PlanStore で行う）。
/// - 地図の中心を勝手に動かさない（初回表示と現在地ボタンの時だけ）。
///
/// バッテリー方針：
/// - 常時高精度GPSは回さない。フォアグラウンドは精度10m級（nearestTenMeters）の継続取得。
/// - バックグラウンド位置更新はしない（修正バッチ3、2026-12-02）。
///   有意な位置変化（significant-change）の監視も、「常に許可（Always）」への
///   格上げ導線も廃止した。現在地が更新されるのはアプリを開いている間だけ。
///   許可は「アプリ使用中のみ（WhenInUse）」で足りる。
@Observable
final class LocationService {
    private(set) var currentFix: CLLocation?
    private(set) var fixDate: Date?
    /// 現在の位置情報の許可状態。設定画面で現状を表示するために公開する。
    private(set) var authorizationStatus: CLAuthorizationStatus

    var hideMode: Bool = false {
        didSet { if hideMode { stop() } }
    }

    /// 新しい位置が適用されるたびに呼ばれるフック。
    /// 現在は「今ここ」の自動追従には使っていない（R7：配置は手動のみが仕様で、
    /// RootView は PlanStore へ繋がない）。将来の明示的な用途のためにフック自体は残す。
    @ObservationIgnored var onLocationFix: ((CLLocation) -> Void)?

    @ObservationIgnored private let location: Location
    @ObservationIgnored private var continuousTask: Task<Void, Never>?
    @ObservationIgnored private var authorizationTask: Task<Void, Never>?

    /// - Parameter location: SwiftLocation の本体。DEBUG ではモックマネージャを
    ///   差し替えたものを注入できる（MockLocationManager.swift 参照）。
    init(location: Location = Location(allowsBackgroundLocationUpdates: false)) {
        self.location = location
        self.authorizationStatus = location.authorizationStatus
        // バッテリー配慮：最高精度の常時取得はしない。10m級でドッグラン規模には十分。
        location.accuracy = .nearestTenMeters
        startAuthorizationMonitoring()
    }

    deinit {
        continuousTask?.cancel()
        authorizationTask?.cancel()
    }

    // MARK: - 公開API

    /// 「アプリ使用中のみ（WhenInUse）」を依頼し、継続取得を始める。
    /// 「常に許可」は求めない（バックグラウンド更新はしない方針）。
    func requestPermissionAndStart() {
        guard !hideMode else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.location.authorizationStatus == .notDetermined {
                _ = try? await self.location.requestPermission(.whenInUse)
                self.authorizationStatus = self.location.authorizationStatus
            }
            self.startMonitoring()
        }
    }

    /// 許可を新たに求めず、許可済みの時だけ継続取得を始める。
    /// 起動時はこちらを使い、許可ダイアログは本人が「現在地へ」や
    /// 「今ここ」を押した時だけ出す（round2 P0-3／dot指摘：
    /// 許可要求は明示操作の時に寄せる。許可済みなら許可状態の監視側が
    /// 自動で取得を始めるため、通常はこれで足りる）
    func startIfAuthorized() {
        guard !hideMode else { return }
        startMonitoring()
    }

    func stop() {
        continuousTask?.cancel()
        continuousTask = nil
        location.stopUpdatingLocation()
    }

    // MARK: - 監視の開始

    private func startMonitoring() {
        guard !hideMode else { return }
        startContinuousMonitoring()
    }

    /// フォアグラウンド用：アプリを開いている間の継続取得（精度10m級）。
    private func startContinuousMonitoring() {
        guard continuousTask == nil else { return }
        guard authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways else { return }
        continuousTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let stream = try await self.location.startMonitoringLocations()
                for await event in stream {
                    if Task.isCancelled { break }
                    switch event {
                    case .didUpdateLocations(let locations):
                        if let last = locations.last { self.applyFix(last) }
                    case .didFailed, .didPaused, .didResume:
                        // 失敗しても画面は壊さない。現在地なし＝日本全体表示の
                        // フォールバックはView側で判断（従来どおり）。
                        break
                    }
                }
            } catch {
                // 開始できなかった場合も画面は壊さない
            }
            self.continuousTask = nil
        }
    }

    /// 許可状態の変化を追って公開プロパティへ反映する。
    /// 端末の設定アプリで許可が変わった場合なども、取れた時点で監視を自動で始める。
    private func startAuthorizationMonitoring() {
        guard authorizationTask == nil else { return }
        authorizationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let stream = await self.location.startMonitoringAuthorization()
            for await event in stream {
                if Task.isCancelled { break }
                self.authorizationStatus = event.authorizationStatus
                if event.authorizationStatus == .authorizedWhenInUse
                    || event.authorizationStatus == .authorizedAlways {
                    self.startMonitoring()
                }
            }
        }
    }

    // MARK: - 位置の適用

    private func applyFix(_ newFix: CLLocation) {
        guard !hideMode else { return }
        // 静止時のGPS揺らぎで画面全体を作り直さない：
        // 前回適用から25m以上動いた時か、2分経った時だけ反映する（プロトタイプの修正を踏襲）
        if let prev = currentFix, let prevDate = fixDate,
           newFix.distance(from: prev) < 25,
           Date().timeIntervalSince(prevDate) < 120 {
            return
        }
        currentFix = newFix
        fixDate = Date()
        onLocationFix?(newFix)
    }
}
