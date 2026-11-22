-- Run from the repository root:
-- .\mpv.com --no-config --load-scripts=no --idle=yes --vo=null --ao=null --script=tests/regressions.lua
-- Playback, subprocesses, and history writes are mocked; no personal data is read.
local real = require "mp"
local real_utils = require "mp.utils"
local real_io = io
local real_os_remove = os.remove
local root = "portable_config/scripts/"
if not real_utils.file_info(root .. "youtube-channel-next.lua") then
    root = real_utils.join_path(real.get_property("working-directory"), "portable_config/scripts/")
end
local function fixture(name, init_cb)
    local s = {props={}, events={}, messages={}, timers={}, jobs={}, commands={}, observers={}, files={}, storage={}, removed_files={}, hooks={}, key_bindings={}, pipe_written={}}
    local m = {msg={info=function() end, error=function() end, warn=function() end, debug=function() end, verbose=function() end}}
    m.get_script_name=function() return name:gsub('%.lua$', '') end
    m.get_property=function(k,d) local v=s.props[k]; if v==nil then return d end; return v end
    m.get_property_bool=function(k,d) local v=s.props[k]; if v==nil then return d end; return v==true or v=='yes' end
    m.get_property_native=m.get_property
    m.get_property_number=function(k,d) local v=s.props[k]; if v==nil then return d end; return tonumber(v) or d end
    m.get_osd_size=function() return s.props['osd-width'] or 1280, s.props['osd-height'] or 720 end
    m.set_property=function(k,v) s.props[k]=v end
    m.set_property_native=m.set_property
    m.set_property_bool=m.set_property
    m.set_property_number=m.set_property
    m.command_native=function(a)
        if a[1]=='expand-path' then
            return a[2]:gsub('^~~/script%-modules/',function() return root .. '../script-modules/' end):gsub('^~~/scripts/',function() return root end):gsub('^~~/', 'mock/')
        end
        if a[1]=='overlay-add' or a[1]=='overlay-remove' then
            s.commands[#s.commands+1]=a
        end
        return {status=0}
    end
    m.command_native_async=function(a,cb) local j={args=a.args,cb=cb,cmd=a}; s.jobs[#s.jobs+1]=j; return j end
    m.abort_async_command=function() s.aborted=(s.aborted or 0)+1 end
    m.commandv=function(...) s.commands[#s.commands+1]={...}; return true end
    m.command=m.commandv
    m.register_event=function(k,cb) s.events[k]=cb end
    m.unregister_event=function(cb) for k,v in pairs(s.events) do if v==cb then s.events[k]=nil end end end
    m.register_script_message=function(k,cb) s.messages[k]=cb end
    m.add_key_binding=function(key,kname,cb)
        if kname and cb then s.key_bindings[kname]=cb end
        if key and cb then s.key_bindings[key]=cb end
    end
    m.add_forced_key_binding=function(key,kname,cb)
        if kname and cb then s.key_bindings[kname]=cb end
        if key and cb then s.key_bindings[key]=cb end
    end
    m.remove_key_binding=function(kname) s.key_bindings[kname]=nil end
    m.add_hook=function(hname,prio,cb) s.hooks[hname]=cb end
    m.add_timeout=function(t,cb)
        local x={cb=cb,delay=t,kill=function(self) self.dead=true end,resume=function(self) self.dead=false end}
        s.timers[#s.timers+1]=x
        return x
    end
    m.observe_property=function(k,t,cb) s.observers[#s.observers+1]={k=k,cb=cb} end
    m.unobserve_property=function(cb)
        for _,v in ipairs(s.observers) do if v.cb==cb then v.dead=true end end
    end
    m.osd_message=function() end
    m.get_time=function() return s.now or 0 end
    m.create_osd_overlay=function() return {remove=function() end,update=function() end} end
    package.loaded.mp=m
    package.loaded['mp.utils']={
        file_info=function(path) return s.files[path] end,
        parse_json=real_utils.parse_json, format_json=real_utils.format_json,
        join_path=real_utils.join_path,
        split_path=real_utils.split_path,
        readdir=function() return {} end,
    }
    package.loaded['mp.options']={
        read_options=function(tbl, sec)
            if s.read_options_override then
                for k,v in pairs(s.read_options_override) do tbl[k]=v end
            end
        end
    }
    io={
        open=function(path,mode)
            mode = mode or 'r'
            if path:find('pipe') then
                if s.pipe_response then
                    local resp = s.pipe_response
                    return {
                        write=function(_,str) s.pipe_written[#s.pipe_written+1]=str end,
                        read=function(_,fmt) return resp end,
                        flush=function() end,
                        close=function() end,
                    }
                end
                return nil
            end
            if mode:find('r') then
                local content = s.storage[path]
                if not content then return nil end
                local pos = 1
                local handle
                handle = {
                    read=function(_,fmt)
                        if fmt=='*a' then
                            local r = content:sub(pos); pos = #content + 1; return r
                        elseif fmt=='*l' or fmt==nil then
                            if pos > #content then return nil end
                            local nl = content:find('\n', pos)
                            local line
                            if nl then line = content:sub(pos, nl-1); pos = nl + 1
                            else line = content:sub(pos); pos = #content + 1 end
                            return line
                        end
                    end,
                    lines=function(self)
                        return function() return self:read('*l') end
                    end,
                    write=function(_,str) s.storage[path] = (s.storage[path] or '') .. tostring(str) end,
                    flush=function() end,
                    close=function() end,
                }
                return handle
            elseif mode:find('w') then
                s.storage[path] = ''
                return {
                    write=function(_,str) s.storage[path] = s.storage[path] .. tostring(str) end,
                    flush=function() end,
                    close=function() end,
                }
            end
            return {write=function() end,close=function() end,flush=function() end}
        end
    }
    os.remove = function(path)
        s.removed_files[#s.removed_files+1] = path
        s.files[path] = nil
        return true
    end
    if init_cb then init_cb(s, m) end
    dofile(root..name)
    function s:event(k, event) if self.events[k] then self.events[k](event) end end
    function s:hook(k) if self.hooks[k] then self.hooks[k]() end end
    function s:fire(delay)
        local pending={}
        for _,timer in ipairs(self.timers) do
            if not timer.dead and timer.delay==delay then pending[#pending+1]=timer end
        end
        for _,timer in ipairs(pending) do timer.dead=true; timer.cb() end
    end
    return s
end

local passed=0
local function check(label, condition)
    assert(condition,label)
    passed=passed+1
    real.msg.info('PASS: '..label)
end
local a='https://www.youtube.com/watch?v=AAAAAAAAAAA'
local b='https://www.youtube.com/watch?v=BBBBBBBBBBB'
local c='https://www.youtube.com/watch?v=CCCCCCCCCCC'
local channel='https://www.youtube.com/@ChannelA'
local result_key='user-data/mpv/ytdl/json-subprocess-result'
local function shared(s,url)
    s.props[result_key]={status=0,stdout=real_utils.format_json({
        webpage_url=url,channel_url=channel,title='Example',channel='Example channel',thumbnail='https://example.com/thumb.jpg'
    })}
end
local function start(s,url)
    s.props.path=url; s:event('start-file'); s:event('file-loaded'); s:fire(3)
end
local function run()
    local s=fixture('youtube-channel-next.lua')
    shared(s,a); start(s,a)
    check('Shared metadata avoids channel resolution subprocess',#s.jobs==1 and s.jobs[1].args[3]=='--flat-playlist')
    s.jobs[1].cb(true,{status=0,stdout=a..'\n'..c..'\n'})
    s.messages['yt-channel-next']()
    check('Next advances beyond current newest upload',s.commands[1][2]==c)
    s.props.path=b; s:event('start-file'); s:event('file-loaded'); s.messages['yt-channel-next']()
    check('New channel never uses old channel during resolution',#s.commands==1)
    s:fire(3)
    check('Metadata belonging to old URL triggers fallback',#s.jobs==2 and s.jobs[2].args[4]=='--print')

    s=fixture('youtube-channel-next.lua'); shared(s,a); start(s,a)
    s.messages['yt-channel-next'](); s.messages['yt-channel-next']()
    check('Navigation joins existing prefetch',#s.jobs==1)
    s.jobs[1].cb(true,{status=0,stdout=a..'\n'..c..'\n'})
    check('Queued next executes once after prefetch',#s.commands==1 and s.commands[1][2]==c)

    s=fixture('youtube-channel-next.lua'); shared(s,a); start(s,a)
    s.messages['yt-channel-next'](); s.props.path=b; s:event('start-file')
    s.jobs[1].cb(true,{status=0,stdout=a..'\n'..c..'\n'})
    check('Old fetch completion cannot change new playback',#s.commands==0)

    s=fixture('youtube-channel-next.lua'); shared(s,a); start(s,a)
    s.messages['yt-channel-next'](); s.jobs[1].cb(false,nil)
    s.messages['yt-channel-next']()
    check('Failed fetch permits retry',#s.jobs==2)

    s=fixture('youtube-channel-next.lua'); shared(s,a); start(s,a)
    s.jobs[1].cb(true,{status=0,stdout=a..'\n'})
    s.messages['yt-channel-next']()
    check('Single-video channel does not reload same video',#s.commands==0)

    s=fixture('clipboard.lua')
    s.props['clipboard/text']=a..'&t=120'; s.messages['clipboard-paste']()
    s.props['clipboard/text']=b; s.messages['clipboard-paste']()
    s.props.path=b; s:event('start-file'); s:event('file-loaded'); s:fire(0.5)
    check('Untimestamped paste cancels previous seek',#s.commands==2)

    s=fixture('clipboard.lua'); s.props.path=b
    s.props['clipboard/text']=a..'&t=120'; s.messages['clipboard-paste']()
    s:event('end-file'); s.props.path=a; s:event('start-file'); s:event('file-loaded'); s:fire(0.5)
    check('Timestamp seek survives replacement of previous file',s.commands[2][1]=='seek' and s.commands[2][2]=='120')

    s=fixture('clipboard.lua'); s.props['clipboard/text']=a..'&t=120'; s.messages['clipboard-paste']()
    s.props.path=a; s:event('start-file'); s:event('file-loaded')
    s.props.path=b; s:event('start-file'); s:fire(0.5)
    check('File switch cancels delayed seek',#s.commands==1)

    s=fixture('clipboard.lua')
    local signed_url='https://example.com/video?index=3&start=0&token=example'
    s.props['clipboard/text']=signed_url; s.messages['clipboard-paste']()
    check('Non-YouTube playback parameters survive paste',s.commands[1][2]==signed_url)
    s.props.pause=true
    s.props['clipboard/text']='"C:/Test Clips/movie.mp4"'; s.messages['clipboard-paste']()
    check('Quoted local path pastes and starts playing',s.commands[2][2]=='C:/Test Clips/movie.mp4' and s.props.pause==false)
    s.props['clipboard/text']=a..'&t=1h'; s.messages['clipboard-paste']()
    s.props.path=a; s:event('start-file'); s:event('file-loaded'); s:fire(0.5)
    check('An hours-only timestamp uses an exact seek',s.commands[4][2]=='3600' and s.commands[4][3]=='absolute+exact')

    s=fixture('pip_manager.lua'); s.props.fullscreen=true; s.messages['pip-managed']()
    s.observers[#s.observers].cb('fullscreen',false)
    local old=s.timers[#s.timers]
    s.messages['pip-managed'](); old.cb()
    check('Cancelled PiP timer cannot enable ontop',s.props.ontop==false and old.dead)
    check('PiP entered from fullscreen exits back to fullscreen',s.props.fullscreen==true)
    s.props.fullscreen=false; s.messages['pip-managed']()
    check('PiP can be entered again after cancellation',s.props.ontop==true)
    s.props.fullscreen=true; s.observers[1].cb('fullscreen',true)
    check('Fullscreen clears active PiP ontop',s.props.ontop==false)

    s=fixture('pip_manager.lua'); s.props.ontop=true; s.props['autofit-larger']='70%x70%'
    s.props['osd-width']=1280; s.props['osd-height']=720
    s.messages['pip-managed']()
    check('PiP lifts autofit cap',s.props['autofit-larger']=='100%x100%' and s.props.ontop==true)
    s.messages['pip-managed'](); s:fire(0.08); s:fire(0.05)
    check('PiP exit restores ontop, autofit and size',s.props.ontop==true
        and s.props['autofit-larger']=='70%x70%' and s.props.geometry=='1280x720')

    s=fixture('pip_manager.lua'); s.props['window-maximized']=true; s.messages['pip-managed']()
    check('PiP from maximized un-maximizes before geometry',s.props['window-maximized']==false and s.props.geometry==nil)
    s.observers[#s.observers].cb(); s:fire(0.1)
    check('PiP geometry applies after leaving maximized',s.props.geometry=='33%+-10+-10')
    s.messages['pip-managed']()
    check('PiP exit returns to maximized with flag still set',s.props['window-maximized']==true
        and s.props['user-data/pip_manager/active']==true)
    s:fire(0.3)
    check('PiP flag clears after maximize settles',s.props['user-data/pip_manager/active']==false)

    s=fixture('playback_preferences.lua'); s.props.path='D:/Media/sample.mp4'
    s.messages['play-pause']()
    check('Play/pause toggles pause mid-video',#s.commands==1 and s.commands[1][1]=='cycle' and s.commands[1][2]=='pause')
    s.props['eof-reached']=true; s.props.pause=true; s.messages['play-pause']()
    check('Play at end of video replays it',s.commands[2][1]=='seek' and s.commands[2][2]==0 and s.props.pause==false)

    s=fixture('history_menu.lua'); shared(s,a); s.props.path=a
    s:event('file-loaded'); s:fire(2)
    check('History uses shared metadata without yt-dlp',#s.jobs==1 and s.jobs[1].args[1]=='ffmpeg')

    s=fixture('history_menu.lua'); shared(s,b); s.props.path=a
    s:event('file-loaded'); s:fire(2)
    check('History rejects metadata for another video',#s.jobs==1 and s.jobs[1].args[1]=='yt-dlp')

    -- Twitch live: yt-dlp's title is a placeholder, the stream title is the description
    local tw='https://www.twitch.tv/somechannel'
    local function twitch(s,extra)
        local j={webpage_url=tw,extractor_key='TwitchStream',title='SomeChannel (live) 2026-11-15 13:27',
            description='  Grand final FURIA vs SPIRIT  \nsecond line',uploader='SomeChannel',is_live=true}
        for k,v in pairs(extra or {}) do j[k]=v end
        s.props[result_key]={status=0,stdout=real_utils.format_json(j)}
        s.props['demuxer-via-network']=true; s.props.path=tw
    end
    s=fixture('stream_title.lua'); twitch(s); s:event('file-loaded')
    check('Twitch live shows the stream title, not the placeholder',
        s.props['file-local-options/force-media-title']=='Grand final FURIA vs SPIRIT')
    s=fixture('stream_title.lua'); twitch(s,{description=''}); s:event('file-loaded')
    check('Twitch live without a description keeps the yt-dlp title',s.props['file-local-options/force-media-title']==nil)
    s=fixture('stream_title.lua'); shared(s,a); s.props['demuxer-via-network']=true; s.props.path=a; s:event('file-loaded')
    check('Other sites keep their own title',s.props['file-local-options/force-media-title']==nil)
    s=fixture('history_menu.lua'); twitch(s,{thumbnail='https://example.com/t.jpg'})
    s:event('file-loaded'); s:fire(2)
    local tj=s.jobs[1]; s.files[tj.args[#tj.args]]={is_file=true,size=300*168*4}; tj.cb(true,{status=0})
    check('History records the Twitch stream title',
        (s.storage['mock/mpv-history.txt'] or ''):find('Grand final FURIA vs SPIRIT',1,true)~=nil)

    -- Emoji splitting for the colour title (pure functions, no mp needed)
    local emoji=dofile('portable_config/script-modules/emoji.lua')
    local function names(text)
        local out={}
        for _,p in ipairs(emoji.split(text)) do out[#out+1]=p.name or ('['..p.text..']') end
        return table.concat(out,' ')
    end
    check('Emoji: flags, tag flag, keycap, ZWJ and VS16 named like Twemoji',
        names('💥 🇭🇰 🏴󠁧󠁢󠁥󠁮󠁧󠁿 #️⃣ 👨‍💻 ❤️ ok')==
        '1f4a5 [ ] 1f1ed-1f1f0 [ ] 1f3f4-e0067-e0062-e0065-e006e-e0067-e007f [ ] 23-20e3 [ ] 1f468-200d-1f4bb [ ] 2764 [ ok]')
    check('Emoji: skin tones and ZWJ keep FE0F only inside ZWJ sequences',
        names('👍🏽')=='1f44d-1f3fd' and names('🏳️‍🌈')=='1f3f3-fe0f-200d-1f308')
    check('Emoji: adjacent flags pair up, a lone regional indicator stays text',
        names('🇺🇸🇯🇵')=='1f1fa-1f1f8 1f1ef-1f1f5' and names('🇺')=='[🇺]')
    check('Emoji: plain text, text-style symbols and bare digits are left alone',
        names('Hong Kong ✔ © 2026 #1')=='[Hong Kong ✔ © 2026 #1]' and names('☺︎')=='[☺︎]')
    check('Emoji: ZWJ fallback name drops FE0F',emoji.alt_name('1f3f3-fe0f-200d-1f308')=='1f3f3-200d-1f308'
        and emoji.alt_name('1f4a5')==nil)

    s=fixture('history_menu.lua'); s.props.path='D:/Media/sample.mp4'
    s.files[s.props.path]={is_file=true,size=1000,mtime=100}
    s:event('file-loaded'); s:fire(2)
    local job=s.jobs[1]; local target=job.args[#job.args]
    s.files[target]={is_file=true,size=300*168*4}
    job.cb(true,{status=0})
    s:event('file-loaded'); s:fire(2)
    check('Unchanged local file reuses valid thumbnail',#s.jobs==1)
    s.files[s.props.path].mtime=101
    s:event('file-loaded'); s:fire(2)
    check('Changed local source regenerates thumbnail',#s.jobs==2 and s.jobs[2].args[#s.jobs[2].args]~=target)
    s.jobs[2].cb(false,{status=1})
    s:event('file-loaded'); s:fire(2)
    check('Failed thumbnail job can be retried',#s.jobs==3)

    -- [P2] pip_manager: Preserve original PiP snapshot during rapid toggles
    s=fixture('pip_manager.lua')
    s.props['osd-width']=1280; s.props['osd-height']=720
    s.messages['pip-managed']() -- enter PiP
    s.props['osd-width']=640; s.props['osd-height']=360
    s.messages['pip-managed']() -- exit PiP (begins 80ms window)
    s.messages['pip-managed']() -- rapid re-entry within 80ms
    s.messages['pip-managed']() -- exit PiP
    s:fire(0.08); s:fire(0.05)
    check('Rapid PiP toggle preserves original window size 1280x720', s.props.geometry=='1280x720')

    -- [P2] single_instance: Preserve pause state when forwarding append request
    s=fixture('single_instance.lua', function(s)
        s.pipe_response = '{"data": 8888}\n'
        s.read_options_override = { action = 'append', pipe_path = '\\\\.\\pipe\\mpv-pipe' }
        s.props.pid = 9999
        s.props.playlist = { { filename = 'test.mkv' } }
    end)
    local unpause_found = false
    for _, write_str in ipairs(s.pipe_written) do
        if write_str:find('"pause"') and write_str:find('false') then unpause_found = true end
    end
    check('Single instance append preserves pause state', not unpause_found)

    s=fixture('single_instance.lua', function(s)
        s.pipe_response = '{"data": 8888}\n'
        s.read_options_override = { action = 'replace', pipe_path = '\\\\.\\pipe\\mpv-pipe' }
        s.props.pid = 9999
        s.props.playlist = { { filename = 'test.mkv' } }
    end)
    unpause_found = false
    for _, write_str in ipairs(s.pipe_written) do
        if write_str:find('"pause"') and write_str:find('false') then unpause_found = true end
    end
    check('Single instance replace unpauses playback', unpause_found)

    -- [P2] history_menu: Delete history entries against latest persisted list
    s=fixture('history_menu.lua', function(s)
        s.storage['mock/mpv-history.txt'] = real_utils.format_json({
            path = a, title = 'Video A', source = 'youtube.com'
        }) .. '\n'
    end)
    s.key_bindings['show_history']()
    -- Background recording appends newly watched video to the persisted file
    s.storage['mock/mpv-history.txt'] = real_utils.format_json({
        path = b, title = 'Video B (New)', source = 'youtube.com'
    }) .. '\n' .. s.storage['mock/mpv-history.txt']
    -- Delete selected entry (Video A)
    s.key_bindings['history_delete']()
    local hist_data = s.storage['mock/mpv-history.txt'] or ''
    check('Delete preserves background recorded entry', hist_data:find('BBBBBBBBBBB', 1, true) ~= nil and hist_data:find('AAAAAAAAAAA', 1, true) == nil)

    s=fixture('history_menu.lua')
    s.props.path='D:/Media/example.mp4'; s:event('file-loaded'); s:fire(2)
    local late_job=s.jobs[1]
    s.key_bindings['show_history'](); s.key_bindings['history_delete']()
    s.files[late_job.args[#late_job.args]]={is_file=true,size=300*168*4}
    late_job.cb(true,{status=0})
    check('A late thumbnail cannot recreate a deleted history entry',s.storage['mock/mpv-history.txt']=='')

    -- [P2] history_menu: Keep thumbnail IDs within mpv supported range 0..63
    s=fixture('history_menu.lua', function(s)
        s.props['osd-width'] = 3840; s.props['osd-height'] = 2160
        local items = ''
        for i = 1, 50 do
            items = items .. real_utils.format_json({
                path = 'https://www.youtube.com/watch?v=vid' .. i,
                title = 'Video ' .. i,
                thumb = 'thumb_' .. i
            }) .. '\n'
            s.files['mock/cache/history_thumbnails/thumb_' .. i .. '.bgra'] = {is_file = true, size = 300*168*4}
        end
        s.storage['mock/mpv-history.txt'] = items
    end)
    s.key_bindings['show_history']()
    local max_overlay_id = 0
    for _, cmd in ipairs(s.commands) do
        if cmd[1] == 'overlay-add' or cmd[1] == 'overlay-remove' then
            local id = cmd[2]
            if type(id) == 'number' and id > max_overlay_id then max_overlay_id = id end
        end
    end
    check('Thumbnail overlay IDs stay within mpv range <= 63', max_overlay_id <= 63)

    -- [P1] quality-menu: Make Auto restore configured format
    s=fixture('quality-menu.lua', function(s)
        s.props['ytdl-format'] = 'bestvideo[height<=1080]+bestaudio/best'
        s.props['options/ytdl-format'] = 'bestvideo[height<=1080]+bestaudio/best'
        s.props.path = a
    end)
    s:event('start-file')
    s.messages['video-format-set'](a, 'bestvideo[height<=720]')
    s:hook('on_load')
    check('Quality menu falls back to a combined format at the selected height',
        s.props['file-local-options/ytdl-format'] == 'bestvideo[height<=720]+(bestaudio/best)/best[height<=720]')
    s.messages['video-format-set'](a, '')
    s:hook('on_load')
    check('Quality menu Auto restores configured format', s.props['file-local-options/ytdl-format'] == 'bestvideo[height<=1080]+bestaudio/best')

    -- [P2] quality-menu: Group audio fallbacks before combining with video
    s=fixture('quality-menu.lua', function(s)
        s.props['ytdl-format'] = 'bestvideo[height<=1080]+bestaudio/best'
        s.props.path = a
    end)
    s:event('start-file')
    s.messages['video-format-set'](a, 'bestvideo[height<=1080]')
    s.messages['audio-format-set'](a, 'bestaudio[abr<=64]/bestaudio')
    s:hook('on_load')
    check('Audio fallbacks are grouped in parentheses', s.props['file-local-options/ytdl-format'] == 'bestvideo[height<=1080]+(bestaudio[abr<=64]/bestaudio)')

    -- [P2] quality-menu: Preserve video quality when changing only audio
    s=fixture('quality-menu.lua', function(s)
        s.props['ytdl-format'] = 'bestvideo[height<=1080]+bestaudio/best'
        s.props['video-params'] = { w = 1920, h = 1080 }
        s.props.path = a
    end)
    s:event('start-file')
    s.messages['audio-format-set'](a, 'bestaudio[acodec^=opus]')
    s:hook('on_load')
    local fmt = s.props['file-local-options/ytdl-format'] or ''
    check('Changing only audio preserves 1080p video quality', fmt:find('1080') ~= nil and fmt:find('acodec^=opus', 1, true) ~= nil and fmt:find('2160') == nil and fmt:find('4320') == nil)

    s=fixture('quality-menu.lua', function(s)
        s.props.path = 'ytdl://' .. a
        s.props['playlist-pos'] = 0
        s.props['playlist/0/id'] = 42
        s.props.seekable = true
        s.props['time-pos'] = 12
    end)
    s:event('start-file', {playlist_entry_id=42})
    s.messages['video-format-set']('ytdl://' .. a, 'bestvideo[height<=720]')
    check('A quality change reloads an explicit ytdl URL',s.commands[#s.commands][1]=='playlist-play-index')
    s:event('start-file', {playlist_entry_id=42})
    s:hook('on_load')
    check('The explicit ytdl URL gets its selected format',s.props['file-local-options/ytdl-format']:find('height<=720',1,true))
    s.props['playlist-pos'] = -1
    s.props.playlist = {{id=42}}
    s:event('end-file', {playlist_entry_id=42, reason='error'})
    check('Failed format switches retry the same entry from idle',
        s.commands[#s.commands][1]=='playlist-play-index' and s.commands[#s.commands][2]=='0')
    s.props['playlist-pos'] = 0
    s:event('start-file', {playlist_entry_id=42})
    s.props['file-local-options/ytdl-format'] = nil
    s:hook('on_load')
    check('The recovery attempt uses the original selector',s.props['file-local-options/ytdl-format']==nil)
    s:event('end-file', {playlist_entry_id=42, reason='error'})
    local command_count = #s.commands
    s.props.path = b
    s.props['playlist/0/id'] = 43
    s:event('start-file', {playlist_entry_id=43})
    s:event('file-loaded')
    check('A failed reload never seeks the next file', #s.commands==command_count)
    -- [Perf] youtube-channel-next shares channel video list with history_menu via user-data
    local s_next = fixture('youtube-channel-next.lua')
    shared(s_next, a); start(s_next, a)
    s_next.jobs[1].cb(true, {status = 0, stdout = a .. '|||Title A\n' .. c .. '|||Title C\n'})
    local shared_ch = s_next.props['user-data/ytdl/channel-videos']
    check('youtube-channel-next publishes shared channel video list', type(shared_ch) == 'table' and type(shared_ch[channel]) == 'table' and #shared_ch[channel] == 2)

    s = fixture('history_menu.lua')
    shared(s, a)
    s.props['user-data/ytdl/channel-videos'] = shared_ch
    s.props.path = a
    s:event('file-loaded'); s:fire(5)
    local ytdlp_flat_jobs = 0
    for _, j in ipairs(s.jobs) do
        if j.args[3] == '--flat-playlist' then ytdlp_flat_jobs = ytdlp_flat_jobs + 1 end
    end
    check('history_menu reuses shared channel list and defers channel thumbnails until menu opens', ytdlp_flat_jobs == 0 and #s.jobs == 0)

    -- cookies_auto: per-site scope. Fake profile so no real cookie store is read.
    local profile=(os.getenv('APPDATA') or '')..'/Mozilla/Firefox/Profiles/test.profile/cookies.sqlite'
    local function cookie_fixture(domains)
        local c=fixture('cookies_auto.lua',function(f) f.read_options_override={enabled=true,domains=domains,firefox_profile='test.profile',notify=false} end)
        c.files[profile]={is_file=true,mtime=1}
        return c
    end
    local function load(c,url) c.props['stream-open-filename']=url; c.props.path=url; c:hook('on_load') end
    local function cookies_active(c)
        local last=c.commands[#c.commands]
        return last~=nil and last[3]=='append'
    end
    s=cookie_fixture('twitch,kick')
    load(s,'https://www.twitch.tv/somechannel')
    check('Twitch URL gets browser cookies',cookies_active(s) and s.commands[1][4]=='cookies-from-browser=firefox:test.profile')
    load(s,a)
    check('YouTube stays anonymous when not in scope',not cookies_active(s))
    load(s,'https://kick.com/somechannel')
    check('Kick URL gets browser cookies',cookies_active(s))
    load(s,'https://nottwitch.tv/x')
    check('Lookalike host does not get cookies',not cookies_active(s))
    load(s,'https://m.twitch.tv/videos/123')
    check('Twitch subdomain gets cookies',cookies_active(s))
    load(s,'C:/videos/twitch.tv.mkv')
    check('Local file never gets cookies',not cookies_active(s))

    s=cookie_fixture('youtube')
    load(s,a)
    check('Default youtube scope still matches YouTube',cookies_active(s))
    load(s,'https://www.twitch.tv/somechannel')
    check('Default youtube scope leaves Twitch anonymous',not cookies_active(s))

    s=cookie_fixture('all')
    load(s,'https://example.com/stream.m3u8')
    check('Scope all matches any network URL',cookies_active(s))

    -- twitch_points: HTTP is mocked; auth_token option avoids reading Firefox.
    local function tp() return fixture('twitch_points.lua',function(f) f.read_options_override={auth_token='tok',interval=60} end) end
    local function url_of(j) return j.args[#j.args] end
    local function body_of(j) for i,v in ipairs(j.args) do if v=='--data-binary' then return j.args[i+1] end end end
    local function reply(j,text,code) j.cb(true,{status=0,stdout=text..'\n'..(code or 200)}) end
    local stream_ok='{"data":{"user":{"id":"111","stream":{"id":"999"}}}}'
    local page='<script src="https://static.twitchcdn.net/config/settings.abc123.js"></script>'
    local function setup(t,login)
        t.props.path='https://www.twitch.tv/'..login; t:event('start-file'); t:event('file-loaded')
        reply(t.jobs[1],'{"user_id":"42","login":"me"}')
        reply(t.jobs[2],stream_ok)
        reply(t.jobs[3],page)
        reply(t.jobs[4],[[x={"spade_url":"https:\/\/spade.example\/track"}]])
    end

    s=tp(); s.props.path='https://www.twitch.tv/videos/12345'; s:event('file-loaded')
    check('Twitch VOD does not start points tracking',#s.jobs==0)
    s.props.path='https://www.youtube.com/watch?v=AAAAAAAAAAA'; s:event('file-loaded')
    check('Non-Twitch URL does not start points tracking',#s.jobs==0)

    s=tp(); setup(s,'somechannel')
    check('Setup validates token then queries stream, page and settings',
        url_of(s.jobs[1]):match('oauth2/validate') and url_of(s.jobs[2]):match('gql')
        and url_of(s.jobs[3])=='https://www.twitch.tv/somechannel' and url_of(s.jobs[4]):match('settings%.abc123%.js'))
    check('Active state is published for the OSC',s.props['user-data/twitch_points'].active==true
        and s.props['user-data/twitch_points'].channel=='somechannel')
    check('Points context is checked immediately after setup',#s.jobs==5 and body_of(s.jobs[5]):match('ChannelPointsContext'))
    reply(s.jobs[5],'{"data":{"community":{"channel":{"self":{"communityPoints":{"balance":10,"availableClaim":{"id":"c1"}}}}}}}')
    check('Available bonus is claimed with channel and claim ids',#s.jobs==6
        and body_of(s.jobs[6]):match('ClaimCommunityPoints') and body_of(s.jobs[6]):match('"claimID":"c1"')
        and body_of(s.jobs[6]):match('"channelID":"111"'))
    check('Balance is published for the OSC',s.props['user-data/twitch_points'].balance==10)
    s.now=7; reply(s.jobs[6],'{"data":{"claimCommunityPoints":{"currentPoints":60}}}')
    check('Claim publishes new balance and claim time',s.props['user-data/twitch_points'].balance==60
        and s.props['user-data/twitch_points'].claimed_at==7)
    s.props.pause=false; s:fire(60)
    check('Unpaused minute sends minute-watched to spade url',url_of(s.jobs[7])=='https://spade.example/track'
        and body_of(s.jobs[7]):match('^data='))
    reply(s.jobs[8],'{"data":{"community":{"channel":{"self":{"communityPoints":{"balance":60,"availableClaim":{"id":"c1"}}}}}}}')
    check('Claimed id is not claimed twice',#s.jobs==8)
    s.props.pause=true; s:fire(60)
    check('Paused minute sends no minute-watched',#s.jobs==9 and body_of(s.jobs[9]):match('ChannelPointsContext'))

    s=tp(); s.props.path='https://www.twitch.tv/chan'; s:event('start-file'); s:event('file-loaded')
    reply(s.jobs[1],'{"user_id":"42","login":"me"}')
    s.props.path='https://www.twitch.tv/other'; s:event('start-file')
    reply(s.jobs[2],stream_ok)
    check('Stale setup callback after file change does nothing',#s.jobs==2)
    check('File change publishes inactive state',s.props['user-data/twitch_points'].active==false)

    s=tp(); s.props.path='https://www.twitch.tv/chan'; s:event('start-file'); s:event('file-loaded')
    reply(s.jobs[1],'{"user_id":"42","login":"me"}')
    reply(s.jobs[2],'{"data":{"user":{"id":"111","stream":null}}}')
    s:fire(60)
    check('Offline channel stops after stream lookup',#s.jobs==2)
    -- storyboard.lua: YouTube sprite-sheet seekbar thumbnails
    local function sb_json(url)
        local frags={}
        for i=1,15 do frags[i]={url='https://i.ytimg.com/sb/x/M'..(i-1)..'.jpg',duration=(i<15) and 45 or 5} end
        return {status=0,stdout=real_utils.format_json({webpage_url=url,formats={
            {format_id='sb1',format_note='storyboard',width=160,height=90,rows=5,columns=5,fragments={{url='https://i.ytimg.com/sb/x/L2.jpg',duration=635}}},
            {format_id='sb0',format_note='storyboard',width=320,height=180,rows=3,columns=3,fragments=frags},
            {format_id='137',width=1920,height=1080},
        }})}
    end
    local function sb_info(s)
        local last
        for _,j in ipairs(s.jobs) do
            if j.cmd[1]=='script-message' and j.cmd[2]=='storyboard-info' then last=real_utils.parse_json(j.cmd[3]) end
        end
        return last
    end
    local function sb_jobs(s,kind)
        local r={}
        for _,j in ipairs(s.jobs) do
            if (kind=='subprocess' and j.cmd.name=='subprocess') or j.cmd[1]==kind then r[#r+1]=j end
        end
        return r
    end
    local function sb_out(job) for _,v in ipairs(job.args) do local o=v:match('^%-%-o=(.*)') if o then return o end end end
    local function sb_done(s,job,size)
        s.files[sb_out(job)]={size=size or 960*540*4}
        job.cb(true,{status=0})
    end
    local function sbstart(url,props)
        local s=fixture('storyboard.lua',function(f) f.read_options_override={enabled=true,max_width=256,max_height=256,overlay_id=43,max_sheets=2,prefetch=1,mpv_path='mpv'} end)
        for k,v in pairs(props or {}) do s.props[k]=v end
        s.props.path=url; s:event('start-file'); s:event('file-loaded')
        return s
    end
    s=sbstart('C:/video.mkv',{['demuxer-via-network']=false})
    check('Storyboard is disabled for local files',sb_info(s).disabled==true)
    s=sbstart(a,{['demuxer-via-network']=true,[result_key]=sb_json(a)})
    local info=sb_info(s)
    check('Storyboard picks largest sheet format and fits to max size',info.disabled==false and info.width==256 and info.height==144)
    s.messages.thumb('100','50.4','60')
    local subs=sb_jobs(s,'subprocess')
    check('Hover converts only the needed sheet first',#subs==1 and subs[1].args[#subs[1].args]=='https://i.ytimg.com/sb/x/M2.jpg')
    sb_done(s,subs[1])
    local adds=sb_jobs(s,'overlay-add')
    -- t=100 -> sheet 3 starts at 90, 5 s per tile -> tile 2 (row 0, col 2)
    check('Ready sheet draws the tile via offset and stride',#adds==1 and adds[1].cmd[2]==43 and adds[1].cmd[3]==50 and adds[1].cmd[4]==60
        and adds[1].cmd[6]==2*320*4 and adds[1].cmd[8]==320 and adds[1].cmd[9]==180 and adds[1].cmd[10]==960*4 and adds[1].cmd[11]==256 and adds[1].cmd[12]==144)
    subs=sb_jobs(s,'subprocess')
    check('Neighbour sheet is prefetched after the hovered one',#subs==2 and subs[2].args[#subs[2].args]=='https://i.ytimg.com/sb/x/M3.jpg')
    s.messages.thumb('101','50','60')
    check('Same tile and position is not redrawn',#sb_jobs(s,'overlay-add')==1)
    s.messages.thumb('110','50','60')
    adds=sb_jobs(s,'overlay-add')
    check('Next tile on same sheet is instant',#adds==2 and adds[2].cmd[6]==180*960*4+320*4 and adds[2].cmd[5]==adds[1].cmd[5]
        and #sb_jobs(s,'subprocess')==2)
    sb_done(s,subs[2]); subs=sb_jobs(s,'subprocess')
    sb_done(s,subs[3])
    check('Sheet farthest from the hover beyond max_sheets is deleted',#s.removed_files==1 and s.removed_files[1]==sb_out(subs[2]))
    s.messages.clear()
    check('Clear removes the overlay',sb_jobs(s,'overlay-remove')[1]~=nil)
    s.messages.thumb('630','0','0')
    subs=sb_jobs(s,'subprocess')
    check('Short last sheet is located',subs[#subs].args[#subs[#subs].args]=='https://i.ytimg.com/sb/x/M14.jpg')
    local pending=subs[#subs]
    s.props.path=b; s:event('start-file')
    check('File change deletes cached sheets and aborts conversion',s.aborted==1 and #s.removed_files>=3)
    local before=#sb_jobs(s,'overlay-add')
    sb_done(s,pending)
    check('Stale conversion after file change draws nothing and is deleted',#sb_jobs(s,'overlay-add')==before
        and s.removed_files[#s.removed_files]==sb_out(pending) and sb_info(s).disabled==true)

    s=sbstart(a,{['demuxer-via-network']=true,[result_key]=sb_json(a)})
    s.messages.thumb('100','50','60')
    sb_done(s,sb_jobs(s,'subprocess')[1])
    s.messages.thumb('500','50','60')
    check('Moving onto an uncached sheet clears the previous thumbnail',#sb_jobs(s,'overlay-remove')==1)

    s=sbstart(a,{['demuxer-via-network']=true,[result_key]=sb_json(a)})
    s.messages.thumb('0','0','0')
    sb_jobs(s,'subprocess')[1].cb(true,{status=1})
    sb_jobs(s,'subprocess')[2].cb(true,{status=1})
    s.messages.thumb('100','0','0')
    sb_jobs(s,'subprocess')[3].cb(true,{status=1})
    s.messages.thumb('200','0','0')
    check('Repeated conversion failures disable storyboard',sb_info(s).disabled==true and #sb_jobs(s,'subprocess')==3)
    s=sbstart(a,{['demuxer-via-network']=true,[result_key]=sb_json(a)})
    s.messages.thumb('0','0','0')
    subs=sb_jobs(s,'subprocess'); sb_done(s,subs[1],123)
    check('Truncated conversion output is rejected',#sb_jobs(s,'overlay-add')==0 and s.removed_files[1]==sb_out(subs[1]))
    s=sbstart(a,{['demuxer-via-network']=true,[result_key]=sb_json(b)})
    check('Storyboard ignores metadata of another video',sb_info(s).disabled==true)

    -- storyboard.lua live mode: random frame captures kept in memory
    local function livestart()
        local s=fixture('storyboard.lua',function(f) f.read_options_override={enabled=true,max_width=4,max_height=4,overlay_id=43,
            max_sheets=2,prefetch=1,mpv_path='mpv',live=true,live_min_interval=20,live_max_interval=60,live_tolerance=60,live_max_frames=2} end)
        s.props['demuxer-via-network']=true
        s.props[result_key]={status=0,stdout=real_utils.format_json({webpage_url=a,is_live=true,live_status='is_live',formats={{format_id='96',width=1920,height=1080}}})}
        s.props['video-out-params']={w=8,h=8}
        s.props['core-idle']=false
        s.props.path=a; s:event('start-file'); s:event('file-loaded')
        return s
    end
    local function last_timer(s) local t; for _,x in ipairs(s.timers) do if not x.dead then t=x end end; return t end
    local function frame(c) return {w=8,h=8,stride=32,format='bgra',data=string.rep(string.char(c[1],c[2],c[3],0),64)} end
    local function grab(s,t,c)
        s.props['time-pos']=t
        local tm=last_timer(s); tm.dead=true; tm.cb()
        local shots=sb_jobs(s,'screenshot-raw')
        shots[#shots].cb(true,frame(c))
    end
    s=livestart()
    check('Live stream without storyboards waits for a frame',sb_info(s).disabled==true and last_timer(s).delay==3)
    grab(s,100,{10,20,30})
    info=sb_info(s)
    check('First live capture enables thumbnails at fitted size',info.disabled==false and info.width==4 and info.height==4)
    local nt=last_timer(s)
    check('Next capture is scheduled at a random gap in range',nt.delay>=20 and nt.delay<=60)
    grab(s,160,{200,100,50})
    s.messages.thumb('105','5','6')
    adds=sb_jobs(s,'overlay-add')
    local addr=adds[1] and adds[1].cmd[5]
    check('Hover shows nearest captured frame from memory',#adds==1 and addr:match('^&%d+$') and adds[1].cmd[8]==4 and adds[1].cmd[10]==16)
    local px=require('ffi').cast('uint8_t*',tonumber(addr:sub(2)))
    check('Captured frame is downscaled with opaque BGRA pixels',px[0]==10 and px[1]==20 and px[2]==30 and px[3]==255 and px[63]==255)
    s.messages.thumb('150','5','6')
    adds=sb_jobs(s,'overlay-add')
    px=require('ffi').cast('uint8_t*',tonumber(adds[2].cmd[5]:sub(2)))
    check('Closer later frame wins',#adds==2 and px[0]==200)
    s.messages.thumb('400','5','6')
    check('No frame within tolerance removes the overlay',#sb_jobs(s,'overlay-remove')==1)
    grab(s,220,{1,1,1})
    s.messages.thumb('95','5','6')
    check('Oldest frame beyond live_max_frames is dropped',#sb_jobs(s,'overlay-add')==2)
    s.props['core-idle']=true
    local before=#sb_jobs(s,'screenshot-raw')
    local tm=last_timer(s); tm.dead=true; tm.cb()
    check('Paused or buffering playback skips the capture and reschedules',#sb_jobs(s,'screenshot-raw')==before and last_timer(s)~=tm)
    s.props['core-idle']=false
    tm=last_timer(s); tm.dead=true; tm.cb()
    local shots=sb_jobs(s,'screenshot-raw')
    s.props.path=b; s:event('start-file')
    check('File change stops live capture',last_timer(s)==nil and sb_info(s).disabled==true)
    shots[#shots].cb(true,frame({9,9,9}))
    check('Stale capture after file change is ignored',sb_info(s).disabled==true and last_timer(s)==nil)

end
local ok,err=xpcall(run,debug.traceback)
io=real_io
os.remove=real_os_remove
if ok then real.msg.info(('All %d regression checks passed'):format(passed))
else real.msg.error(err) end
real.commandv('quit',ok and 0 or 1)
