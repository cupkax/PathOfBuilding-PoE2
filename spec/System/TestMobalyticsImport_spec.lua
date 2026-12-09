-- The fixture is a trimmed but otherwise untouched capture of a real Mobalytics build page.
-- The point of testing against the real shape rather than a hand-written table is drift: this
-- spec exists to tell you which upstream rebase or Mobalytics payload change broke the importer.
describe("TestMobalyticsImport", function()
	local FIXTURE = "../spec/System/fixtures/mobalytics_build.html"
	local PROFILE_FIXTURE = "../spec/System/fixtures/mobalytics_profile_build.html"
	local BUILD_URL = "https://mobalytics.gg/poe-2/builds/ice-shot-deadeye-leveling-guide"
	local PROFILE_URL = "https://mobalytics.gg/poe-2/profile/guythatdies/builds/0-5-5-gemling-twisters"

	local function fixtureHtml(path)
		path = path or FIXTURE
		local file = assert(io.open(path, "r"), "fixture missing: " .. path)
		local html = file:read("*a")
		file:close()
		return html
	end

	local importer

	before_each(function()
		newBuild()
		importer = new("MobalyticsImport"):MobalyticsImport()
	end)

	it("recognises Mobalytics build URLs and nothing else", function()
		assert.is_true(importer:Matches(BUILD_URL))
		assert.is_true(importer:Matches("http://mobalytics.gg/poe-2/builds/some_other-build"))
		-- Builds also live under a user's profile.
		assert.is_true(importer:Matches(PROFILE_URL))
		assert.is_false(importer:Matches("https://mobalytics.gg/poe-2/ranger-builds"))
		assert.is_false(importer:Matches("https://mobalytics.gg/poe-2/profile/guythatdies"))
		assert.is_false(importer:Matches("https://pobb.in/abcdef"))
		assert.is_false(importer:Matches(""))
	end)

	it("reads a build from a profile page, which uses a different accessor", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml(PROFILE_FIXTURE)))
		assert.are.equal(2, #doc.data.buildVariants.values)

		assert.are.equal(2, importer:ImportDocument(build, doc))
		assert.are.equal("Mercenary", build.spec.curClassName)
		assert.are.equal("Gemling Legionnaire", build.spec.curAscendClassName)

		local titles = { }
		for _, spec in ipairs(build.treeTab.specList) do
			titles[spec.title or ""] = true
		end
		assert.is_true(titles["Early Endgame"])
		assert.is_true(titles["Taming Swap"])
	end)

	it("extracts the build document from the page payload", function()
		local doc, err = importer:ExtractDocument(fixtureHtml())
		assert.is_nil(err)
		assert.is_not_nil(doc)
		assert.are.equal(2, #doc.data.buildVariants.values)
	end)

	it("reports a useful error when the payload is missing", function()
		local doc, err = importer:ExtractDocument("<html><body>Just a moment...</body></html>")
		assert.is_nil(doc)
		assert.is_not_nil(err)
	end)

	it("creates one loadout per build variant, in the order the page lists them", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		assert.are.equal(2, importer:ImportDocument(build, doc))

		-- Two variants means exactly two loadouts: the empty one the build started with is
		-- reused, not left behind as an unexplained "Default".
		assert.are.equal(2, #build.treeTab.specList)
		-- Order follows the content-variants widget, which is the order the reader sees.
		assert.are.equal("1-14/act 1", build.treeTab.specList[1].title)
		assert.are.equal("15-21/act 2", build.treeTab.specList[2].title)
	end)

	it("names every set of a loadout so it does not show up as Default", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		importer:ImportDocument(build, doc)

		local function titleOf(sets, orderList, index)
			local id = orderList[index]
			return id and sets[id] and sets[id].title
		end
		-- SyncLoadouts only groups the four sets into one loadout when their titles match.
		assert.are.equal("1-14/act 1", titleOf(build.itemsTab.itemSets, build.itemsTab.itemSetOrderList, 1))
		assert.are.equal("1-14/act 1", titleOf(build.skillsTab.skillSets, build.skillsTab.skillSetOrderList, 1))
		assert.are.equal("1-14/act 1", titleOf(build.configTab.configSets, build.configTab.configSetOrderList, 1))
	end)

	it("keeps braces in a variant title from hijacking the loadout list", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		-- Mobalytics authors decorate variant names like "Act 1 {1}". PoB reads "{n}" in a set
		-- title as a linked-loadout directive, which pulls those loadouts to the end of the list
		-- and rebuilds their names, so the braces have to go.
		doc.content[1].data.childrenVariants[1].title = "Act 1 {1}"
		importer:ImportDocument(build, doc)

		assert.are.equal("Act 1 (1)", build.treeTab.specList[1].title)
		assert.is_nil(build.treeTab.specList[1].title:match("%{"))
	end)

	it("resolves every node, gem and item in the fixture", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		importer:ImportDocument(build, doc)
		-- The whole point of the unresolved counter: an empty report means the mapping still lines
		-- up with both PoB's data and Mobalytics' payload.
		assert.are.equal("", importer:Report())
	end)

	it("imports the passive tree with the right class and ascendancy", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		importer:ImportDocument(build, doc)

		assert.are.equal("Ranger", build.spec.curClassName)
		assert.are.equal("Deadeye", build.spec.curAscendClassName)

		local allocated = 0
		for _ in pairs(build.spec.allocNodes) do
			allocated = allocated + 1
		end
		-- Last variant allocates 29 main + 6 ascendancy nodes, plus the class root.
		assert.is_true(allocated >= 35)
	end)

	it("imports equipment into the matching slots", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		importer:ImportDocument(build, doc)

		local function baseInSlot(slotName)
			local slot = build.itemsTab.slots[slotName]
			local item = slot and slot.selItemId ~= 0 and build.itemsTab.items[slot.selItemId]
			return item and item.baseName
		end
		-- Values are from the final ("15-21/act 2") variant, which is the one left active.
		assert.are.equal("Recurve Bow", baseInSlot("Weapon 1"))
		assert.are.equal("Broadhead Quiver", baseInSlot("Weapon 2"))
		assert.are.equal("Felt Cap", baseInSlot("Helmet"))
		assert.are.equal("Lapis Amulet", baseInSlot("Amulet"))
		assert.are.equal("Thawing Charm", baseInSlot("Charm 1"))

		-- Item text carries no sockets, and PoB drops the runes of an item without them.
		local bow = build.itemsTab.items[build.itemsTab.slots["Weapon 1"].selItemId]
		assert.are.same({ "Lesser Storm Rune", "Lesser Glacial Rune" }, bow.runes)
	end)

	it("imports skill gems as socket groups with their supports", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		importer:ImportDocument(build, doc)

		assert.are.equal(6, #build.skillsTab.socketGroupList)

		local iceShot
		for _, group in ipairs(build.skillsTab.socketGroupList) do
			local first = group.gemList[1]
			if first and first.gemId == data.gemForBaseName["ice shot"] then
				iceShot = group
			end
		end
		assert.is_not_nil(iceShot)
		-- Ice Shot carries two supports in this variant.
		assert.are.equal(3, #iceShot.gemList)
		assert.is_true(iceShot.gemList[2].support)
	end)

	it("still resolves the gem slugs older pages used", function()
		-- Pages cached before Mobalytics switched to display-name slugs used grantedEffectId.
		local index = importer:GemIndex()
		assert.is_not_nil(index["ice-shot"])
		assert.are.equal(index["ice-shot"], index["iceshotplayer"])
		assert.are.equal(index["elemental-armament-ii"], index["supportelementalarmamentplayertwo"])
	end)

	it("takes rune names from the page rather than guessing them", function()
		-- Mobalytics renders an inline rune mention as a static-data widget carrying both the slug
		-- and the display name. Quotes arrive backslash-escaped because it sits in a JS string.
		local page = [[<script>window.__PRELOADED_STATE__={} ;</script>]]
			.. [[{\"iconStyle\":\"square-rounded\",\"id\":\"soulcore-runeenhance\",]]
			.. [[\"isShowLabel\":true,\"label\":\"Iron Rune\",\"type\":\"static-data-widget\"}]]
		importer:HarvestRuneLabels(page)

		assert.are.equal("Iron Rune", importer.runeLabels["soulcore-runeenhance"])
		-- The stated name wins, and tiers of it are derived from that name.
		assert.are.equal("Iron Rune", importer:RuneName("soulcore-runeenhance"))
		assert.are.equal("Greater Iron Rune", importer:RuneName("soulcore-runeenhancegreater"))
		-- The hand-written stem map still backs up anything the page never mentions.
		assert.are.equal("Lesser Storm Rune", importer:RuneName("soulcore-runelightninglesser"))
		-- Unknown slugs stay nil so they get reported rather than silently mis-applied.
		assert.is_nil(importer:RuneName("soulcore-runespecial9"))
	end)

	it("never returns a rune name PoB does not know", function()
		importer:HarvestRuneLabels([[{\"id\":\"soulcore-madeup\",\"label\":\"Not A Real Rune\"}]])
		assert.are.equal("Not A Real Rune", importer.runeLabels["soulcore-madeup"])
		assert.is_nil(importer:RuneName("soulcore-madeup"))
	end)

	it("leaves the build alone when there is no usable PoB code", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		-- This build's pobCode is null, as most are. A stub or an undecodable code must not get
		-- as far as build:Init, which would replace the build with nothing.
		assert.is_false(importer:ImportOfficialCode(build, doc))

		doc.data.pobCode = string.rep("x", 500)
		assert.is_false(importer:ImportOfficialCode(build, doc))
		assert.is_not_nil(build.treeTab)
	end)

	it("sets character level from the variant's level band", function()
		local doc = assert(importer:ExtractDocument(fixtureHtml()))
		importer:ImportDocument(build, doc)
		-- "15-21/act 2" is imported last.
		assert.are.equal(21, build.characterLevel)
	end)
end)
