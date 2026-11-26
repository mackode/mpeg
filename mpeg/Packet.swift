//
//  Packet.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 09/09/2019.
//  Copyright © 2019 pl.mackode. All rights reserved.
//

import Foundation

/**
 Demuxed MPEG-PS packet.

 The type maps directly to the various MPEG-PES start codes (see
 `PacketTypes`). `pts` is the presentation time stamp of the packet in
 seconds - not all packets have one.
 */
struct Packet {
    var type: UInt8
    var pts: Double?
    var data: [UInt8]

    var length: Int {
        return self.data.count
    }
}
