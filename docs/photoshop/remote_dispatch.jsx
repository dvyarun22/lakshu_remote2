#target photoshop
/*
 * THAANVI Album Studio — Remote Command Center Dispatcher (ES3 / PS CC+)
 * Reads photoshop/remote_ps_job.json, executes the requested function from
 * photoshop/remote_ps_actions.jsx, and writes photoshop/remote_ps_result.json.
 *
 * Upgraded:
 *   - Forwards strict options (strict_orientation, strict_rect_black_mask,
 *     candid_big_frame, keep_group_together, photo_meta) to remotePlacePhotosIntoMasks
 *   - Writes placed_paths, skipped_orientation, remaining_empty, and mask orientation
 *     counts back to remote_ps_result.json so mobile/PC only hide actually placed photos!
 */

(function () {
    var scriptFile = new File($.fileName);
    var psDir = scriptFile.parent.fsName;
    var jobFile = new File(psDir + "/remote_ps_job.json");
    var resFile = new File(psDir + "/remote_ps_result.json");
    var actionsFile = new File(psDir + "/remote_ps_actions.jsx");

    var prevDialogs = null;
    var prevRuler = null;
    try { prevDialogs = app.displayDialogs; app.displayDialogs = DialogModes.NO; } catch (eD) {}
    try { prevRuler = app.preferences.rulerUnits; app.preferences.rulerUnits = Units.PIXELS; } catch (eR) {}

    function esc(s) {
        return String(s || "")
            .replace(/\\/g, "\\\\")
            .replace(/"/g, '\\"')
            .replace(/\r/g, "\\r")
            .replace(/\n/g, "\\n");
    }

    function jsonStrArr(arr) {
        var out = [];
        if (arr && arr.length) {
            for (var i = 0; i < arr.length; i++) {
                out.push('"' + esc(arr[i]) + '"');
            }
        }
        return "[" + out.join(", ") + "]";
    }

    function writeResult(jobId, action, obj) {
        try {
            var okVal = (obj && obj.ok) ? "true" : "false";
            var lines = [
                "{",
                '  "job_id": "' + esc(jobId) + '",',
                '  "action": "' + esc(action) + '",',
                '  "ok": ' + okVal + ',',
                '  "message": "' + esc((obj && obj.message) || "") + '",',
                '  "error": "' + esc((obj && obj.error) || "") + '",',
                '  "document": "' + esc((obj && obj.document) || "") + '",',
                '  "width_px": ' + Math.round(Number((obj && obj.width_px) || 0)) + ',',
                '  "height_px": ' + Math.round(Number((obj && obj.height_px) || 0)) + ',',
                '  "masks_found": ' + Math.round(Number((obj && obj.masks_found) || 0)) + ',',
                '  "vertical_masks": ' + Math.round(Number((obj && obj.vertical_masks) || 0)) + ',',
                '  "horizontal_masks": ' + Math.round(Number((obj && obj.horizontal_masks) || 0)) + ',',
                '  "square_masks": ' + Math.round(Number((obj && obj.square_masks) || 0)) + ',',
                '  "hero_candid_masks": ' + Math.round(Number((obj && obj.hero_candid_masks) || 0)) + ',',
                '  "selected": ' + Math.round(Number((obj && obj.selected) || 0)) + ',',
                '  "placed": ' + Math.round(Number((obj && obj.placed) || 0)) + ',',
                '  "remaining_empty": ' + Math.round(Number((obj && obj.remaining_empty) || 0)) + ',',
                '  "moved_to_finishing": ' + Math.round(Number((obj && obj.moved_to_finishing) || 0)) + ',',
                '  "detection_mode": "' + esc((obj && obj.detection_mode) || "") + '",',
                '  "placed_paths": ' + jsonStrArr(obj && obj.placed_paths) + ',',
                '  "skipped_orientation": ' + jsonStrArr(obj && obj.skipped_orientation) + ',',
                '  "has_document": ' + ((obj && obj.has_document) ? "true" : "false") + ',',
                '  "path": "' + esc((obj && obj.path) || "") + '"',
                "}"
            ];
            resFile.encoding = "UTF-8";
            if (resFile.open("w")) {
                resFile.write(lines.join("\n") + "\n");
                resFile.close();
            }
        } catch (eW) {}
    }

    function readJob() {
        if (!jobFile.exists) return null;
        try {
            jobFile.encoding = "UTF-8";
            if (!jobFile.open("r")) return null;
            var txt = jobFile.read();
            jobFile.close();
            if (!txt) return null;
            if (txt.charCodeAt(0) === 0xFEFF) txt = txt.slice(1);
            return eval("(" + txt + ")");
        } catch (e) {
            try { jobFile.close(); } catch (e2) {}
            return null;
        }
    }

    try {
        var job = readJob();
        if (!job) {
            writeResult("", "unknown", { ok: false, error: "remote_ps_job.json not found or invalid." });
            return;
        }
        var jobId = String(job.job_id || "");
        var action = String(job.action || "");
        if (!actionsFile.exists) {
            writeResult(jobId, action, { ok: false, error: "remote_ps_actions.jsx missing." });
            return;
        }
        $.evalFile(actionsFile);

        var out = { ok: false, error: "Unsupported remote action: " + action };
        if (action === "open_psd") out = remoteOpenPSD(job.psd_path);
        else if (action === "show_layers") out = remoteShowLayersPanel();
        else if (action === "select_masks") out = remoteSelectMaskFrames(job.count, { strict_rect_black_mask: job.strict_rect_black_mask });
        else if (action === "find_photos") out = remoteFindPhotoByNumber(job.numbers, job.folder);
        else if (action === "place_photos") {
            out = remotePlacePhotosIntoMasks(job.photo_paths, {
                strict_orientation: job.strict_orientation,
                strict_rect_black_mask: job.strict_rect_black_mask,
                candid_big_frame: job.candid_big_frame,
                keep_group_together: job.keep_group_together,
                use_selected_masks: job.use_selected_masks,
                allow_orientation_fallback: job.allow_orientation_fallback,
                move_to_finishing_in_jsx: job.move_to_finishing_in_jsx,
                album_mode: job.album_mode,
                photo_meta: job.photo_meta
            });
        }
        else if (action === "subject_cutout") out = remoteSubjectCutout();
        else if (action === "save_psd") out = remoteSavePSD(job.out_path);
        else if (action === "export_jpg") out = remoteExportJPG(job.out_path, job.quality);
        else if (action === "undo") out = remoteUndo();
        else if (action === "doc_status") out = remoteGetDocumentStatus();

        writeResult(jobId, action, out);
    } catch (e) {
        writeResult("", "error", { ok: false, error: String(e.message || e) });
    } finally {
        if (prevRuler !== null) {
            try { app.preferences.rulerUnits = prevRuler; } catch (eR2) {}
        }
        if (prevDialogs !== null) {
            try { app.displayDialogs = prevDialogs; } catch (eD2) {}
        }
    }
})();
