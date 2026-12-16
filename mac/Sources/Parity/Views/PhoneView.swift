import SwiftUI
import MapKit

/// Phone dashboard: battery, network, storage, ringer / Do Not Disturb, and Find my phone.
struct PhoneView: View {
    @State private var confirmForget = false
    @ObservedObject var model: AppModel
    @State private var camera: MapCameraPosition = .automatic

    private func bytes(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(title: "Phone", subtitle: model.connected ? (model.phoneName.isEmpty ? "Connected" : model.phoneName) : "Offline") {
                    Button { model.refreshStatus() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(RoundStyle(size: 34)).accessibilityLabel("Refresh")
                }.padding(.horizontal, -28)

                if !model.connected { InstallOnPhoneCard() }
                heroCard
                quickActions

                if let s = model.status {
                    if !s.batteryUnrestricted {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.bad)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Your phone may stop syncing in the background").font(.system(size: 15, weight: .semibold))
                                Text("Battery saving is limiting Parity. On the phone: Settings → Apps → Parity → Battery → Unrestricted. Open “Keep connected” in Parity on the phone for your brand’s extra steps.")
                                    .font(.system(size: 13)).foregroundStyle(Color.pbSub)
                                Button("Open on phone") { model.openPhoneSettings() }.buttonStyle(.pbGhostSmall)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).card()
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 16, alignment: .top), GridItem(.flexible(), spacing: 16, alignment: .top)], spacing: 16) {
                        batteryCard(s)
                        networkCard(s)
                        storageCard(s)
                        soundCard(s)
                    }
                } else {
                    HStack { ProgressView().controlSize(.small); Text(model.connected ? "Reading phone status…" : "Connect your phone to see its status.").foregroundStyle(Color.pbSub) }.card()
                }

                findCard
                if let s = model.status { healthCard(s) }
                connectionCard
            }.padding(.horizontal, 28).padding(.bottom, 28)
        }
        .onAppear { model.refreshStatus() }
        .onChange(of: model.location) { _, l in
            if let l { camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: l.lat, longitude: l.lon), span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006))) }
        }
    }

    // MARK: hero, actions, health, connection

    var heroCard: some View {
        let s = model.status
        return HStack(spacing: 24) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(red: 0.08, green: 0.16, blue: 0.23)).frame(width: 64, height: 116)
                RoundedRectangle(cornerRadius: 15, style: .continuous).fill(LinearGradient(colors: [Color.pbAccent.opacity(0.55), Color.pbAccent.opacity(0.15)], startPoint: .top, endPoint: .bottom)).frame(width: 56, height: 108)
                VStack(spacing: 2) {
                    Capsule().fill(Color.white.opacity(0.5)).frame(width: 14, height: 4).padding(.top, 8)
                    Spacer()
                    Text(model.connected ? "\(s?.battery ?? 0)%" : "–").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.white)
                    Spacer()
                }.frame(width: 56, height: 108)
            }
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.phoneName.isEmpty ? "Your phone" : model.phoneName).font(.system(size: 22, weight: .semibold)).tracking(-0.4)
                    Text(model.connected ? "Connected to this Mac" : "Not connected").font(.system(size: 13)).foregroundStyle(Color.pbSub)
                }
                HStack(spacing: 8) {
                    pill(model.connected ? "Online" : "Offline", icon: "circle.fill", tint: model.connected ? .good : .bad)
                    if let s, model.connected {
                        pill(s.net == "wifi" ? (s.wifiName.isEmpty ? "Wi-Fi" : s.wifiName) : (s.net == "cell" ? "Mobile data" : "No network"), icon: s.net == "wifi" ? "wifi" : "antenna.radiowaves.left.and.right")
                        pill(s.charging ? "Charging" : "On battery", icon: s.charging ? "bolt.fill" : "battery.50")
                        pill(s.dnd ? "Do Not Disturb" : (s.ringer == "silent" ? "Silent" : (s.ringer == "vibrate" ? "Vibrate" : "Ringer on")), icon: s.dnd ? "moon.fill" : "bell.fill")
                    }
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 4).card()
    }

    func pill(_ text: String, icon: String, tint: Color? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: icon == "circle.fill" ? 7 : 11)).foregroundStyle(tint ?? Color.pbSub)
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }.padding(.horizontal, 12).frame(height: 28).well(14)
    }

    var quickActions: some View {
        let items: [(String, String, () -> Void)] = [
            ("Send files", "arrow.up.doc", { let p = NSOpenPanel(); p.allowsMultipleSelection = true; if p.runModal() == .OK { model.sendFiles(p.urls) } }),
            ("Send clipboard", "doc.on.clipboard", { if let t = NSPasteboard.general.string(forType: .string), !t.isEmpty { model.sendClip(t) } }),
            ("Messages", "bubble.left", { withAnimation(Sidebar.glideAnimation) { model.page = .messages } }),
            ("Phone settings", "gearshape", { model.openPhoneSettings() }),
        ]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 16) {
            ForEach(items.indices, id: \.self) { i in
                Button(action: items[i].2) {
                    VStack(spacing: 10) {
                        Image(systemName: items[i].1).font(.system(size: 20, weight: .regular)).frame(width: 44, height: 44).well(22)
                        Text(items[i].0).font(.system(size: 13, weight: .medium))
                    }.frame(maxWidth: .infinity).padding(.vertical, 14).raised(24, small: true)
                }.buttonStyle(.plain).disabled(!model.connected).opacity(model.connected ? 1 : 0.5)
            }
        }
    }

    func healthCard(_ s: PhoneStatus) -> some View {
        let rows: [(String, String, Bool)] = [
            ("Background sync", s.batteryUnrestricted ? "Battery saving won't stop Parity" : "Battery saving may stop syncing", s.batteryUnrestricted),
            ("Location", s.locationOK ? "Allowed: Find my phone and Wi-Fi name work" : "Not allowed: needed for Find my phone and Wi-Fi name", s.locationOK),
            ("Do Not Disturb control", s.dndAccess ? "Allowed: you can change sound mode from here" : "Not allowed on the phone", s.dndAccess),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            Label("Access and health", systemImage: "checkmark.shield").font(.system(size: 15, weight: .semibold))
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 12) {
                    Image(systemName: rows[i].2 ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(rows[i].2 ? Color.good : Color.bad).font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rows[i].0).font(.system(size: 14, weight: .medium))
                        Text(rows[i].1).font(.system(size: 12)).foregroundStyle(Color.pbSub)
                    }
                    Spacer()
                    if !rows[i].2 { Button("Fix on phone") { model.openPhoneSettings() }.buttonStyle(.pbGhostSmall) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).card()
    }

    var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Connection", systemImage: "lock.shield").font(.system(size: 15, weight: .semibold))
            VStack(spacing: 8) {
                infoRow("Security", "Encrypted end to end (AES-GCM)")
                infoRow("Link", "Local network, port 8788")
                infoRow("Last update", model.status?.updated.formatted(date: .abbreviated, time: .shortened) ?? "–")
            }
            HStack {
                Text("Forgetting the phone removes the pairing. You will need to scan the QR code again.").font(.system(size: 12)).foregroundStyle(Color.pbSub)
                Spacer()
                Button("Forget this phone") { confirmForget = true }.buttonStyle(.pbGhostSmall)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
        .confirmationDialog("Forget this phone?", isPresented: $confirmForget) {
            Button("Forget phone", role: .destructive) { model.forgetPhone() }
        } message: { Text("You will need to pair again to reconnect.") }
    }

    func infoRow(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(Color.pbSub); Spacer(); Text(v).fontWeight(.medium) }.font(.system(size: 13))
    }

    // MARK: cards

    func batteryCard(_ s: PhoneStatus) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Battery", systemImage: s.charging ? "battery.100.bolt" : "battery.75").font(.system(size: 15, weight: .semibold))
            Text("\(s.battery)%").font(.system(size: 38, weight: .semibold)).tracking(-1)
                .foregroundStyle(s.battery <= 20 && !s.charging ? Color.bad : Color.pbText)
            bar(Double(s.battery) / 100, color: s.battery <= 20 && !s.charging ? .bad : .good)
            Text(s.charging ? "Charging" : (s.battery <= 20 ? "Low. You'll be alerted" : "On battery") + (s.temp.map { String(format: " · %.0f °C", $0) } ?? ""))
                .font(.system(size: 12)).foregroundStyle(Color.pbSub)
        }.frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading).card()
    }

    func networkCard(_ s: PhoneStatus) -> some View {
        let wifi = s.net == "wifi"
        let quality = ["No signal", "Weak", "Fair", "Good", "Excellent"][max(0, min(4, s.wifiLevel))]
        return VStack(alignment: .leading, spacing: 12) {
            Label("Network", systemImage: wifi ? "wifi" : (s.net == "cell" ? "antenna.radiowaves.left.and.right" : "wifi.slash")).font(.system(size: 15, weight: .semibold))
            HStack(spacing: 12) {
                if wifi {
                    Image(systemName: "wifi", variableValue: Double(max(0, min(4, s.wifiLevel))) / 4).font(.system(size: 24)).foregroundStyle(Color.pbText)
                        .accessibilityLabel("Signal: \(quality)")
                }
                Text(wifi ? (s.wifiName.isEmpty ? "Wi-Fi" : s.wifiName) : (s.net == "cell" ? "Mobile data" : "No connection"))
                    .font(.system(size: 22, weight: .semibold)).lineLimit(1)
            }
            if wifi {
                Text("\(quality) signal" + (s.wifiRssi < 0 ? " · \(s.wifiRssi) dBm" : "")).font(.system(size: 13)).foregroundStyle(Color.pbSub)
                if s.wifiName.isEmpty && s.wifiHidden {
                    Text("To show the network name, allow Location on your phone and turn Location on.").font(.system(size: 12)).foregroundStyle(Color.pbSub)
                }
            }
            Text("Updated \(s.updated.formatted(date: .omitted, time: .shortened))").font(.system(size: 12)).foregroundStyle(Color.pbSub)
        }.frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading).card()
    }

    func storageCard(_ s: PhoneStatus) -> some View {
        let used = s.storageTotal - s.storageFree
        return VStack(alignment: .leading, spacing: 12) {
            Label("Storage", systemImage: "internaldrive").font(.system(size: 15, weight: .semibold))
            Text(bytes(s.storageFree) + " free").font(.system(size: 22, weight: .semibold))
            bar(s.storageTotal > 0 ? Double(used) / Double(s.storageTotal) : 0, color: Color.pbDark)
            Text("\(bytes(used)) used of \(bytes(s.storageTotal))" + (s.ramTotal > 0 ? " · RAM \(bytes(s.ramFree)) free" : "")).font(.system(size: 12)).foregroundStyle(Color.pbSub)
        }.frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading).card()
    }

    func soundCard(_ s: PhoneStatus) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Sound", systemImage: s.dnd ? "moon.fill" : "bell.fill").font(.system(size: 15, weight: .semibold))
            Picker("", selection: Binding(get: { s.ringer }, set: { model.setRinger($0) })) {
                Text("Ring").tag("normal"); Text("Vibrate").tag("vibrate"); Text("Silent").tag("silent")
            }.pickerStyle(.segmented).labelsHidden().tint(Color.pbDark)
            Toggle("Do Not Disturb", isOn: Binding(get: { s.dnd }, set: { model.setDND($0) })).toggleStyle(.switch).disabled(!s.dndAccess)
            if !s.dndAccess {
                Text("Allow “Do Not Disturb access” for Parity on the phone to control silent mode and DND.").font(.system(size: 12)).foregroundStyle(Color.pbSub)
                Button("Open on phone") { model.openPhoneSettings() }.buttonStyle(.pbGhostSmall).controlSize(.small)
            }
        }.frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading).card()
    }

    var findCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Find my phone", systemImage: "location.fill").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 12) {
                Button { model.ringing ? model.stopRingingPhone() : model.ringPhone() } label: {
                    Label(model.ringing ? "Stop ringing" : "Ring phone", systemImage: model.ringing ? "bell.slash.fill" : "bell.and.waves.left.and.right.fill")
                }.buttonStyle(.pbInkSmall).disabled(!model.connected)
                Button { model.locatePhone() } label: {
                    if model.locating { ProgressView().controlSize(.small) } else { Label("Show location", systemImage: "mappin.and.ellipse") }
                }.buttonStyle(.pbGhostSmall).disabled(!model.connected || model.locating)
                Spacer()
                Text("Rings at full volume for 60 seconds, even in silent mode.").font(.system(size: 12)).foregroundStyle(Color.pbSub)
            }
            if let l = model.location {
                Map(position: $camera) {
                    Marker(model.phoneName.isEmpty ? "Your phone" : model.phoneName, systemImage: "iphone.gen3", coordinate: CLLocationCoordinate2D(latitude: l.lat, longitude: l.lon))
                    MapCircle(center: CLLocationCoordinate2D(latitude: l.lat, longitude: l.lon), radius: max(10, l.accuracy)).foregroundStyle(Color.pbAccent.opacity(0.35))
                }
                .frame(height: 260).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text("Within about \(Int(l.accuracy)) m · \(l.time.formatted(date: .omitted, time: .shortened))").font(.system(size: 12)).foregroundStyle(Color.pbSub)
            } else if model.status?.locationOK == false {
                Text("To show the location, allow “Location: all the time” for Parity on the phone.").font(.system(size: 12)).foregroundStyle(Color.pbSub)
            }
        }.card()
    }

    func bar(_ f: Double, color: Color) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.pbWell).overlay(Capsule().strokeBorder(Color.pbHair, lineWidth: 0.5))
                Capsule().fill(color).frame(width: max(6, g.size.width * min(1, max(0, f))))
            }
        }.frame(height: 8)
    }
}
