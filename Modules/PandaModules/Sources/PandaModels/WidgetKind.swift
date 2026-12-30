/// Kinds of the home screen widgets.
/// The suffix separates them from the widgets before the printer selection: iOS keeps placed
/// widgets without a configuration, and those can't be loaded with an intent based one.
public enum WidgetKind {
    public static let printState = "PrintStateWidget.v2"
    public static let ams = "AMSWidget.v2"
    public static let camera = "CameraWidget.v2"
    public static let printerOverview = "PrinterOverviewWidget.v2"
}
