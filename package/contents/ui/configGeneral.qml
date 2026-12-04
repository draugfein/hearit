import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_latencyMs: latencySpin.value
    property alias cfg_autoNormalizeGain: autoNormalizeCheck.checked
    property alias cfg_showMonitors: showMonitorsCheck.checked
    property alias cfg_leftClickToggles: leftClickTogglesCheck.checked
    property alias cfg_pollInterval: pollIntervalSpin.value

    Kirigami.FormLayout {
        QQC2.CheckBox {
            id: leftClickTogglesCheck
            Kirigami.FormData.label: "Taskbar click:"
            text: "Left-click quick-toggles pinned/last input (middle-click opens list)"
        }

        QQC2.SpinBox {
            id: latencySpin
            Kirigami.FormData.label: "Loopback latency (ms):"
            from: 5
            to: 200
            stepSize: 5
        }

        QQC2.CheckBox {
            id: autoNormalizeCheck
            Kirigami.FormData.label: "Input gain protection:"
            text: "Auto-reset maxed analog inputs (e.g. Line In / Mic) to hardware 0 dB when enabling loopback"
        }

        QQC2.CheckBox {
            id: showMonitorsCheck
            Kirigami.FormData.label: "Monitor sources:"
            text: "Show output monitor sources in list (may cause audio feedback)"
        }

        QQC2.SpinBox {
            id: pollIntervalSpin
            Kirigami.FormData.label: "Status sync interval (s):"
            from: 2
            to: 60
            stepSize: 1
        }
    }
}
