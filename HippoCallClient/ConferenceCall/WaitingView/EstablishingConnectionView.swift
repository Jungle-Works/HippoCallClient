//
//  EstablishingConnectionView.swift
//  HippoCallClient
//
//  Created by Arohi Sharma on 26/10/20.
//

import Foundation

class EstablishingConnectionView : UIView {
    
    //MARK:- IBOutlets
    
    @IBOutlet var label_Connecting : UILabel!{
        didSet{
            label_Connecting.text = HippoCallClientStrings.establishingConnection
        }
    }
    
    static var shared: EstablishingConnectionView!
    
    //MARK:- Functions
    
    class  func loadView(with frame: CGRect)-> EstablishingConnectionView? {
        let view = HippoCallClientBundle.loadNib("EstablishingConnectionView", as: EstablishingConnectionView.self)
        view?.frame = frame
        view?.clipsToBounds = true
        return view
    }
    
    
}
