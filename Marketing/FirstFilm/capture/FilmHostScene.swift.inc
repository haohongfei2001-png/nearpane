    // Temporary photography entry in the disposable worktree. Playback, views,
    // lifecycle, screenshot intake and attachment executor are production code.
    func filmV6HostScene(_ session:NativeAcceptanceSession) async throws {
        let env=ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true",let outPath=env["FILM_V6_OUTPUT"],
              let lrcPath=env["FILM_V6_LRC"],let displayID=UInt32(env["NEARPANE_FILM_DISPLAY_ID"] ?? ""),
              let screen=NSScreen.screens.first(where:{($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID})
        else { throw CocoaError(.fileReadNoPermission) }
        let output=URL(fileURLWithPath:outPath,isDirectory:true)
        let showTray=env["FILM_V6_SCENE"] == "dual"
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        func save(_ name:String,_ value:[String:Any]) {
            if let bytes=try? JSONSerialization.data(withJSONObject:value,options:[.prettyPrinted,.sortedKeys]) {
                try? bytes.write(to:output.appendingPathComponent(name),options:.atomic)
            }
        }
        if let wallpaper=env["FILM_V6_WALLPAPER"] {
            do { try NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath:wallpaper),for:screen,options:[.imageScaling:NSImageScaling.scaleProportionallyUpOrDown.rawValue]) }
            catch { save("wallpaper-error.json",["error":String(describing:error)]) }
        }
        let embedded=EmbeddedModules(support:session.support.appendingPathComponent("Nearpane"),testSession:nil,candidate:true)
        modules=embedded;connectManagementNavigation(embedded)
        let store=FileConfigurationStore(url:session.support.appendingPathComponent("Nearpane/host-configuration.json"))
        var config=try store.load()
        config.modules=BuiltinCatalog.productManifests.map {
            ModulePreference(id:$0.id,enabled:$0.id == BuiltinCatalog.lyrics || (showTray && $0.id == BuiltinCatalog.screenshots))
        }
        let order=showTray ? [BuiltinCatalog.screenshots,BuiltinCatalog.lyrics] : [BuiltinCatalog.lyrics]
        config.modules.sort { (order.firstIndex(of:$0.id) ?? 99) < (order.firstIndex(of:$1.id) ?? 99) }
        try store.save(config)
        let host=embedded.makeHost(store:store,provider:UnavailableDesktopProvider());self.host=host
        await host.start();await embedded.voice.waitForTransition()
        if showTray { await embedded.tray.connect() }
        embedded.filmExposeRealSurfaces()
        guard let model=embedded.filmActualLyricsModel else { throw CocoaError(.featureUnsupported) }
        model.settings.onlineLyrics=false;model.settings.appearance = .light;model.settings.completedWelcome=true
        model.selectPlayer(.appleMusic)
        updater=ApplicationUpdater(allowNetwork:false)
        settingsScreens.update(SystemScreens.geometry());settingsNavigation.showModules();showSettings()
        let management=settings?.window;management?.orderOut(nil)
        let initial=FilmDualCards.photographySize(lyricsHeight:embedded.filmActualLyricsHeight,trayRows:embedded.tray.rowCount,showTray:showTray)
        let camera=NSPanel(contentRect:NSRect(x:0,y:0,width:280,height:max(1,initial.height)),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        camera.isOpaque=false;camera.backgroundColor = .clear;camera.hasShadow=false
        camera.level = .floating;camera.hidesOnDeactivate=false;camera.acceptsMouseMovedEvents=true
        camera.contentView=NSHostingView(rootView:FilmDualCards(host:host,modules:embedded,showTray:showTray))
        let geometry:[String:Any]=[
            "sourceCommit":env["GITHUB_SHA"] ?? "unknown","productBaseline":"825af38cbe7f7dab2155d7f3aaae5518fc1e85c6",
            "displayID":displayID,"screenFrame":[screen.frame.minX,screen.frame.minY,screen.frame.width,screen.frame.height],
            "backingScale":screen.backingScaleFactor,"systemReduceMotion":NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "logicalWidth":280,"photographyScale":1,"canonicalTrayHeights":[FilmDualCards.canonicalTrayHeight(rows:1),FilmDualCards.canonicalTrayHeight(rows:2)],
            "surface":"Current production SurfaceGlass/surfaceCard and original HostLyricsCard/TraySurface; no restyled replacement",
            "panelLifecycle":"Window ordered out only when actual production content height is zero; no opacity simulation",
            "rightAnchor":28,"topAnchor":52,"showTray":showTray,"emptyOwnedProfile":session.support.path,
            "actualAttachmentExecutor":true,"unreleasedArtworkDescriptorFix":true,"pid":ProcessInfo.processInfo.processIdentifier
        ]
        save("camera-geometry.json",geometry);save("host-prepared.json",geometry)
        var imported=false;var ready=false;var records:[[String:Any]]=[];var commandID=""
        for sample in 0..<12000 {
            if !imported,model.snapshot.selection != nil { imported=model.filmImportLocalLyrics(URL(fileURLWithPath:lrcPath)) }
            let wanted=FilmDualCards.photographySize(lyricsHeight:embedded.filmActualLyricsHeight,trayRows:embedded.tray.rowCount,showTray:showTray)
            let target=NSRect(x:screen.frame.maxX-280-28,y:screen.frame.maxY-max(1,wanted.height)-52,width:280,height:max(1,wanted.height))
            if camera.frame != target { camera.setFrame(target,display:true);camera.contentView?.layoutSubtreeIfNeeded() }
            if wanted.height>0 { if !camera.isVisible { camera.orderFrontRegardless() } }
            else if camera.isVisible { camera.orderOut(nil) }
            if let data=try? Data(contentsOf:output.appendingPathComponent("command.json")),
               let command=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
               let id=command["id"] as? String,id != commandID {
                commandID=id
                if command["action"] as? String == "show-management" {
                    settingsNavigation.showModules();showSettings()
                    management?.setFrame(NSRect(x:screen.frame.minX+120,y:screen.frame.maxY-112-740,width:1180,height:740),display:true)
                    management?.orderFrontRegardless()
                    save("management-shown.json",["commandID":id,"uptime":ProcessInfo.processInfo.systemUptime])
                }
                if command["action"] as? String == "authorize-attachments" {
                    Task { @MainActor in
                        await embedded.tray.authorizeAttachments(in:.chrome)
                        save("attachment-authorization.json",["commandID":id,"actualProductMethod":true,
                            "mayAttach":embedded.tray.mayAttach,"savedConsent":embedded.tray.savedAttachmentConsent,
                            "notice":embedded.tray.attachmentAccessNotice as Any? ?? NSNull(),"uptime":ProcessInfo.processInfo.systemUptime])
                    }
                }
            }
            let record:[String:Any]=[
                "sample":sample,"uptime":ProcessInfo.processInfo.systemUptime,"unixTime":Date().timeIntervalSince1970,
                "title":model.title,"player":model.snapshot.player?.rawValue ?? "none","state":String(describing:model.snapshot.state),
                "positionMS":model.playbackPositionMS as Any? ?? NSNull(),"currentCueIndex":model.currentCueIndex as Any? ?? NSNull(),
                "controlsVisible":model.controlsVisible,"artworkBytes":model.snapshot.artwork?.count ?? 0,
                "lyricsHeight":embedded.filmActualLyricsHeight,"trayConnected":embedded.tray.connected,
                "trayRowCount":embedded.tray.rowCount,"trayCanonicalHeight":FilmDualCards.canonicalTrayHeight(rows:embedded.tray.rowCount),
                "panelFrame":[camera.frame.minX,camera.frame.minY,camera.frame.width,camera.frame.height],
                "trayVisibleIDs":embedded.tray.visibleIDs.map(\.uuidString),"trayIssue":embedded.tray.issue as Any? ?? NSNull(),
                "mayAttach":embedded.tray.mayAttach,"attachmentAccessNotice":embedded.tray.attachmentAccessNotice as Any? ?? NSNull(),
                "hostOrder":host.registry.preferences.filter(\.enabled).map(\.id),
                "frontmostBundleID":NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none",
                "cameraVisible":camera.isVisible,"mouseLocation":[NSEvent.mouseLocation.x,NSEvent.mouseLocation.y]
            ]
            records.append(record)
            if !ready,model.artwork != nil,model.leadCues.count>0,model.snapshot.state == .playing {
                ready=true;save("host-ready.json",record)
            }
            if sample % 3 == 0 { save("host-state.json",record) }
            if sample % 100 == 0 { save("host-state-timeline.json",["samples":records]) }
            if FileManager.default.fileExists(atPath:output.appendingPathComponent("stop").path) { break }
            try? await Task.sleep(for:.milliseconds(33))
        }
        save("host-state-timeline.json",["samples":records]);camera.close();management?.close()
        host.stop();await embedded.finishStopping()
    }
