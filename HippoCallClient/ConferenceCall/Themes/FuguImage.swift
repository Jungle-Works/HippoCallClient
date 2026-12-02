//
//  FuguImage.swift
//  HippoCallClient
//
//  Created by Shubham Sharma on 21/04/20.
//  Copyright © 2020 Vishal. All rights reserved.
//

import UIKit

class FuguImage {
    
    class var userImagePlaceholder:UIImage? {
        HippoCallClientBundle.image(named: "user_image_placeholder")
    }
    
    class var callAccept :UIImage? {
        HippoCallClientBundle.image(named: "connectCall")
    }
    
    class var callReject :UIImage? {
        HippoCallClientBundle.image(named: "disconnectCall")
    }

}
