--[[
	MusicaTimecodeSync — mueve un Sound de Roblox al mismo punto de la canción que suena en tu
	dispositivo (web Música), para que el Timecoder dispare las luces a la vez que tu música.

	Cómo funciona:
	  · La web Música avisa a su servidor de qué canción suena y por qué segundo va (al poner,
	    pausar, saltar o cortarse, y cada 10 s).
	  · Este script pregunta cada segundo a la API de Música (GET /api/v1/now) y coloca el Sound
	    enlazado a esa canción en el mismo segundo: lo arranca, lo pausa o lo recoloca si se desvía.
	  · El Timecoder arranca el show cuando ese Sound empieza a sonar (Config → SoundStart).

	Qué necesitas (una vez):
	  1. Game Settings → Security → «Allow HTTP Requests» activado.
	  2. Un token de Música de «Solo leer» (Música → Configuración → API → Crear token).
	     Ponlo tú en la propiedad (atributo) «Token» de este script, o mejor como secreto
	     «musica_token» (Game Settings → Security → Secrets) si lo tienes disponible.
	  3. Un Sound por canción con la misma canción subida a Roblox (o la que use el show),
	     y enlazarlo en TimecoderSystem → Components → Config → SoundStart:
	         ["Nombre del show"] = workspace.MiSound,
	     Si la música la oyes desde tu dispositivo, pon el Volume de ese Sound a 0.
	  4. Añadir la canción a SONGS (abajo). El id de YouTube sale en la Salida al sonar
	     una canción que aún no está en la lista.
]]

local HttpService = game:GetService("HttpService")

local CONFIG = {
	URL = "https://musica.lucasquintas237.workers.dev/api/v1/now",
	POLL = 1, -- segundos entre preguntas (la API deja 120 por minuto por token)
	MAX_DRIFT = 0.3, -- si el Sound se separa más que esto (en segundos), se recoloca
	OFFSET = 0, -- ajuste fino en segundos: positivo adelanta las luces, negativo las retrasa

	-- canción -> Sound. La clave puede ser el id de YouTube (11 caracteres) o un trozo del
	-- título (sin distinguir mayúsculas). Ejemplos:
	--   ["dQw4w9WgXcQ"] = workspace.MiCancionSound,
	--   ["columbia"] = workspace.ColumbiaSound,
	SONGS = {},
}

local function log(...)
	print("[MusicaSync]", ...)
end

-- Authorization: secreto «musica_token» si existe; si no, el atributo «Token» del script
local function authHeader()
	local ok, secret = pcall(function()
		return HttpService:GetSecret("musica_token")
	end)
	if ok and secret then
		return secret:AddPrefix("Bearer ")
	end
	local t = script:GetAttribute("Token")
	if type(t) == "string" and t ~= "" then
		return "Bearer " .. t
	end
	return nil
end

local function soundFor(track)
	if not track then
		return nil
	end
	local id = track.id or ""
	local title = string.lower(track.title or "")
	for key, sound in CONFIG.SONGS do
		if typeof(sound) == "Instance" and sound:IsA("Sound") then
			if key == id or (#key > 0 and string.find(title, string.lower(key), 1, true)) then
				return sound
			end
		end
	end
	return nil
end

local current = nil -- Sound que se está siguiendo
local lastTrackId = nil
local lastError = "" -- para que el primer resultado (bien o mal) se diga en la Salida

local function stopCurrent()
	if current then
		current:Stop()
		current = nil
	end
end

local function follow(d, rtt)
	local track = d.track
	local trackId = track and track.id or nil
	local sound = soundFor(track)

	if trackId ~= lastTrackId then
		lastTrackId = trackId
		if track then
			if sound then
				log(`Suena «{track.title}» de {track.artist} -> {sound:GetFullName()}`)
			else
				log(`Suena «{track.title}» de {track.artist} (id {trackId}): no está en SONGS, no se sigue`)
			end
		end
	end

	if sound ~= current then
		stopCurrent()
		current = sound
	end
	if not sound then
		return
	end

	if d.playing and d.online then
		-- dónde va la canción ahora: lo que dijo el servidor más medio viaje de vuelta
		local target = (tonumber(d.position) or 0) + rtt / 2 + CONFIG.OFFSET
		if sound.TimeLength > 0 and target >= sound.TimeLength then
			sound:Stop()
			return
		end
		target = math.max(0, target)
		if not sound.IsPlaying then
			-- Play() arranca en la última TimePosition puesta por un script
			sound.TimePosition = target
			sound:Play()
			log(string.format("Arranca en %.2f s", target))
		elseif math.abs(sound.TimePosition - target) > CONFIG.MAX_DRIFT then
			log(string.format("Recoloca: iba en %.2f s, la canción va en %.2f s", sound.TimePosition, target))
			sound.TimePosition = target
		end
	elseif sound.IsPlaying then
		sound:Pause()
		log("Pausa")
	end
end

local function poll()
	local auth = authHeader()
	if not auth then
		return "Falta el token: ponlo en el atributo «Token» de este script (o el secreto musica_token)"
	end
	local t0 = os.clock()
	local ok, res = pcall(function()
		return HttpService:RequestAsync({
			Url = CONFIG.URL,
			Method = "GET",
			Headers = { Authorization = auth },
		})
	end)
	local rtt = os.clock() - t0
	if not ok then
		return "No se pudo conectar (¿está activado Allow HTTP Requests?): " .. tostring(res)
	end
	if not res.Success then
		if res.StatusCode == 401 then
			return "Token no válido o borrado (401)"
		end
		return `La API respondió {res.StatusCode}: {res.Body}`
	end
	local okJson, d = pcall(function()
		return HttpService:JSONDecode(res.Body)
	end)
	if not okJson or type(d) ~= "table" then
		return "Respuesta rara de la API"
	end
	follow(d, rtt)
	return nil
end

log("En marcha. Canciones en SONGS:", (function()
	local n = 0
	for _ in CONFIG.SONGS do
		n += 1
	end
	return n
end)())

while true do
	local started = os.clock()
	local err = poll()
	if err ~= lastError then
		lastError = err
		if err then
			warn("[MusicaSync] " .. err)
		else
			log("Conectado con Música")
		end
	end
	task.wait(math.max(0.1, CONFIG.POLL - (os.clock() - started)))
end
