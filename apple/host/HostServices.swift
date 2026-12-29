// Keep shared/app's names identical when the Apple host links the service
// separately. Other hosts compile Services.swift into the app itself.
import ShakerServices

typealias ShakerHost = ShakerServices.ShakerHost
typealias ShakerHostService = ShakerServices.ShakerHostService
