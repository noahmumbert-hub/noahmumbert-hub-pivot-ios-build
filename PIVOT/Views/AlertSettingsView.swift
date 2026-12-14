import SwiftUI
import UserNotifications

struct AlertSettingsView: View {
    @Environment(\.pivotAccent) private var accent
    @EnvironmentObject private var store: DashboardStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Park", value: store.selectedPark?.name ?? "No park selected")
                    LabeledContent("Ride alerts", value: store.alertsEnabled ? "On" : "Off")
                    if store.selectedPark == nil {
                        Text("Choose a park before turning on ride alerts.").foregroundStyle(.secondary)
                    } else if store.alertsEnabled {
                        Button("Turn off ride alerts", role: .destructive) { store.disableAlerts() }
                    } else {
                        Button("Turn on ride alerts") { Task { await store.enableAlerts() } }
                            .disabled(store.isRequestingAlertPermission)
                    }
                    if store.notificationService.authorizationStatus == .denied {
                        Label("Notifications are blocked. Enable PIVOT in iPhone Settings → Notifications.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                } footer: {
                    Text("Alerts follow your selected park. Choose No park to pause them.")
                }
                .listRowBackground(Color.pivotSurface)
                Section {
                    Toggle("Favorites only", isOn: preferenceBinding(\.favoritesOnly))
                        .accessibilityIdentifier("Alerts favorites only")
                    if store.alertPreferences.favoritesOnly {
                        Text(store.favoriteRideIDsForSelectedPark.isEmpty
                             ? "Star a ride or choose favorites in Plan to receive alerts for this park."
                             : "Uses your favorites for this park.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("Notify me about", selection: preferenceBinding(\.mode)) {
                        ForEach(NativeAlertPreferences.Mode.allCases) { mode in Text(mode.label).tag(mode) }
                    }.accessibilityIdentifier("Alert mode")
                    if store.alertPreferences.mode == .threshold {
                        Stepper(value: preferenceBinding(\.threshold), in: 0...180, step: 5) {
                            Text("At or below \(store.alertPreferences.threshold) min")
                        }.accessibilityIdentifier("Alert wait threshold")
                        Text("Only a new, fresh wait crossing from above your limit triggers an alert. Unknown waits never count as zero.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: { Text("Smart alerts") } footer: {
                    Text("Each ride can send one alert of each type every 15 minutes. Opening PIVOT, switching parks or reconnecting won’t trigger an alert. Turn alerts on above to start.")
                }
                .listRowBackground(Color.pivotSurface)
                Section("Live Reopen Radar") {
                    Text(store.selectedPark == nil
                         ? "Choose a park to use the Lock Screen and Notification Center Live Activity."
                         : "The Lock Screen shows the most popular ride currently down or a ride you pin in Closures & park weather. Live Activities work even with notifications off.")
                }
                .listRowBackground(Color.pivotSurface)
                Section("While PIVOT is open") {
                    Text("PIVOT checks rides every 5 seconds and refreshes when you return. While the app is in the background, alerts and status updates pause. The closure timer keeps counting, and old status data is marked paused.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.pivotSurface)
            }
            .tint(accent)
            .navigationTitle("Smart ride alerts")
            .pivotFormStyle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }

    }
    private func preferenceBinding<Value>(_ keyPath: WritableKeyPath<NativeAlertPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { store.alertPreferences[keyPath: keyPath] },
            set: { value in
                var next = store.alertPreferences
                next[keyPath: keyPath] = value
                store.updateAlertPreferences(next)
            }
        )
    }
}
