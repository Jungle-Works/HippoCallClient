//
//  JitsiCallManager+CallKitExtension.swift
//  HippoCallClient
//
//  Created by Arohi Sharma on 11/09/20.
//  Copyright © 2020 Vishal. All rights reserved.
//

//import JitsiMeetSDK
//import WebRTC
import CallKit

extension JitsiCallManager {

//    func performAnswerCall(UUID: UUID, perform action: CXAnswerCallAction) {
//        self.checkIfOfferIsSent { (status) in
//            if status{
//                action.fulfill()
//            }else{
//                action.fail()
//            }
//        }
//    }
//    func performAnswerCall(UUID: UUID) {
//        self.checkIfOfferIsSent { (status) in
////            if status{
////                action.fulfill()
////            }else{
////                action.fail()
////            }
//        }
//    }

//    func performEndCall(UUID: UUID) {
//        if activeCall?.isGroupCall ?? false{
//            if self.isCallJoined{
//                self.userDidTerminatedConference()
//            }else{
//                groupCallCancelled()
//            }
//        }else{
//            if self.isCallJoined{
//                // send call hungup if call is joined
//                self.userDidTerminatedConference()
//            }else{
//                //send reject conference for call rejection
//                self.sendCallRejected()
//            }
//        }
//    }

    //end call from callkit
    func reportEndCallToCallKit(_ uid : String, _ reason : CXCallEndedReason){
        NSLog("[CallKitDiag] reportEnd uid=%@ reason=%ld providerSet=%@ from=%@", uid, reason.rawValue, "\(provider != nil)", Thread.callStackSymbols.dropFirst().first ?? "")
        guard let uuid = UUID(uuidString: uid) else {
            return
        }
        self.provider?.reportCall(with: uuid, endedAt: nil, reason: reason)
    }
}
