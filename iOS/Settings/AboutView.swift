//
//  AboutView.swift
//  NetNewsWire-iOS
//
//  Created by Stuart Breckenridge on 15/09/2025.
//  Copyright © 2025 Ranchero Software. All rights reserved.
//

import SwiftUI
import RSCore

struct AboutView: View {
	var body: some View {
		ScrollView(.vertical) {
			VStack(alignment: .center, spacing: 12) {
				Image("nnwFeedIcon")
					.resizable()
					.frame(width: 100, height: 100)
					.clipShape(RoundedRectangle(cornerRadius: 20))

				Text(verbatim: "Rillink")
					.font(.largeTitle)

				Text(verbatim: "Rillink \(Bundle.main.versionNumber) (build \(Bundle.main.buildNumber))")
					.foregroundStyle(.secondary)
					.textSelection(.enabled)

				Text("Modified from [NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire) (MIT License)")
					.foregroundStyle(.secondary)

				Text("[github.com/Yorks0n/read](https://github.com/Yorks0n/read)")

				VStack(spacing: 6) {
					Text(verbatim: "Upstream NetNewsWire Credits")
						.bold()
						.foregroundStyle(.secondary)
						.padding(.top, 16)
					AboutCreditView(contributorType: "Original Author", contributors: [.brentSimmons])
					AboutCreditView(contributorType: "Contributing Developers", contributors: [.mauriceParker, .stuartBreckenridge])
					AboutCreditView(contributorType: "Feedly Syncing", contributors: [.kielGillard])
					AboutCreditView(contributorType: "NewsBlur Syncing", contributors: [.anhDo])
					AboutCreditView(contributorType: "Under-the-hood magic & CSS", contributors: [.nateWeaver])
					AboutCreditView(contributorType: "Newsfoot (JS footnote displayer)", contributors: [.andrewBrehaut])
					AboutCreditView(contributorType: "Featuring additional contributions from", contributors: [.danielJalkut, .joeHeck, .olofHellman, .rizwanMohamedIbrahim, .philViso, .others])
				}

				VStack(spacing: 6) {
					Text(verbatim: "Open Source Acknowledgments")
						.bold()
						.foregroundStyle(.secondary)
						.padding(.top, 16)
					Text("Built upon [NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire) by Brent Simmons and contributors, and [FMDB](https://github.com/ccgus/fmdb) by [Flying Meat Software](http://flyingmeat.com/).")
				}

				Text(verbatim: "Copyright © 2002-2026 Brent Simmons & Rillink contributors")
					.font(.caption)
					.foregroundStyle(.secondary)
					.padding(.bottom)
			}
			.scenePadding(.horizontal)
		}
		.multilineTextAlignment(.center)
		.background(Color(uiColor: .systemBackground))
		.navigationBarTitleDisplayMode(.inline)
	}
}

#Preview {
	AboutView()
}
