//
//  DatasetMenuWording.swift
//  The session items of the File menu (Save Session) and the Dataset menu. They said "Session Sidecar" while the panel they open says
//  "Save Session": one word for the file that keeps a dataset's analysis.
//

enum DatasetMenuWording {
    static let saveSession = "Save Session"
    static let saveResult = "Save Current Result to Session"
    static let saveCalibration = "Save Calibration to Session"
    static let allowAccess = "Allow Access to Session File…"
    static let change = "Change Session File…"
    static let ignore = "Ignore Session…"
    static let all = [saveSession, saveResult, saveCalibration, allowAccess, change, ignore]
}
