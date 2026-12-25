import SecurityInterface
import SwiftUI
import WebKit

/// What the lock in the address field opens: whether the connection is secure, who the
/// certificate was issued to and by, and the site's tracker blocking switch.
struct SiteInfoPopover: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var settings = SettingsStore.shared

    private var host: String { tab.url?.host ?? "" }
    private var isSecure: Bool { tab.committedURL?.scheme == "https" && tab.hasOnlySecureContent }
    private var certificate: CertificateSummary? { tab.webView.serverTrust.flatMap(CertificateSummary.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: isSecure ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(isSecure ? Color.green : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(BrowserSettings.siteKey(host))
                        .font(.headline)
                    Text(statusText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let certificate {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    row("Issued to", certificate.subject)
                    row("Issued by", certificate.issuer)
                    if let expiry = certificate.expiry {
                        row("Expires", expiry.formatted(date: .abbreviated, time: .omitted))
                    }
                }
                Button("Show Certificate…") { showCertificate() }
                    .controlSize(.small)
            }

            Divider()

            BlockingSwitch(tab: tab, blocked: tab.blocked, host: host)
        }
        .padding(16)
        .frame(width: 320)
    }

    private var statusText: String {
        if tab.committedURL?.scheme != "https" {
            return "Your connection to this site isn't encrypted. Don't enter passwords or payment details."
        }
        if !tab.hasOnlySecureContent {
            return "Parts of this page aren't encrypted, such as images or scripts."
        }
        return "Your connection to this site is encrypted and its certificate is valid."
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
        }
        .font(.system(size: 12))
    }

    private func showCertificate() {
        guard let trust = tab.webView.serverTrust else { return }
        SFCertificatePanel.shared().runModal(for: trust, showGroup: true)
    }
}

/// Turns blocking on and off for the site, and says what was blocked on the page.
private struct BlockingSwitch: View {
    let tab: BrowserTab
    @ObservedObject var blocked: BlockedRequests
    let host: String
    @ObservedObject private var settings = SettingsStore.shared

    private var isOffEverywhere: Bool { !settings.values.blockTrackers && !settings.values.blockAds }
    private var isBlocking: Bool { settings.values.blocksContent(on: host) }

    var body: some View {
        Toggle(isOn: Binding(
            get: { isBlocking },
            set: {
                settings.values.setBlocksContent($0, on: host)
                tab.reload()
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Block trackers and ads")
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .disabled(isOffEverywhere)
    }

    private var status: String {
        if isOffEverywhere { return "Turned off in Privacy settings." }
        if !isBlocking { return "Paused on this website." }
        return "\(blocked.summary) Turn off if the website doesn't work properly."
    }
}

/// The parts of a site's certificate worth showing at a glance.
struct CertificateSummary {
    let subject: String
    let issuer: String
    let expiry: Date?

    init?(trust: SecTrust) {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            return nil
        }
        subject = SecCertificateCopySubjectSummary(leaf) as String? ?? "Unknown"
        issuer = chain.count > 1 ? (SecCertificateCopySubjectSummary(chain[1]) as String? ?? "Unknown") : "Self-signed"

        var expiry: Date?
        let keys = [kSecOIDX509V1ValidityNotAfter] as CFArray
        if let values = SecCertificateCopyValues(leaf, keys, nil) as? [CFString: Any],
           let entry = values[kSecOIDX509V1ValidityNotAfter] as? [CFString: Any],
           let seconds = entry[kSecPropertyKeyValue] as? NSNumber {
            expiry = Date(timeIntervalSinceReferenceDate: seconds.doubleValue)
        }
        self.expiry = expiry
    }
}
