// Keep shared/app's names identical when the Apple host links the service
// separately. Other hosts compile Services.swift into the app itself.
import PlaygroundServices

typealias PlaygroundHost = PlaygroundServices.PlaygroundHost
typealias PlaygroundHostService = PlaygroundServices.PlaygroundHostService
