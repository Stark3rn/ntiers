<?php

declare(strict_types=1);

function env(string $name, ?string $default = null): ?string
{
    $value = getenv($name);
    return $value === false || $value === '' ? $default : $value;
}

/**
 * @return array{0: MongoDB\Driver\Manager, 1: string} [manager, "db.collection"]
 */
function mongo_collection(string $collection): array
{
    $uri = env('MONGODB_URI', 'mongodb://localhost:27017/ntiers');
    $database = env('MONGODB_DATABASE', 'ntiers');
    $manager = new MongoDB\Driver\Manager($uri);

    return [$manager, $database . '.' . $collection];
}

/**
 * @return array{0: MongoDB\Driver\Manager, 1: string} [manager, "db.collection"]
 */
function mongo_jokes_collection(): array
{
    return mongo_collection('jokes');
}

const JOKES_CACHE_KEY = 'ntiers:jokes:latest';
const JOKES_CACHE_TTL = 60;

/**
 * Connexion Redis, ou null si indisponible.
 */
function redis_client(): ?Redis
{
    static $client = false;
    if ($client !== false) {
        return $client;
    }

    try {
        $redis = new Redis();
        $redis->connect(
            env('REDIS_HOST', 'localhost'),
            (int) env('REDIS_PORT', '6379'),
            1.0
        );
        $password = env('REDIS_PASSWORD');
        if ($password !== null) {
            $redis->auth($password);
        }
        $client = $redis;
    } catch (Throwable $e) {
        error_log('riz-goler: redis indisponible: ' . $e->getMessage());
        $client = null;
    }

    return $client;
}

/*
 * Captcha : service Django interne (chart oidc/captcha), appelé côté serveur.
 * L'image est relayée en data: URI, donc le formulaire marche quel que soit le
 * nom utilisé (web.*, alb.*) sans exposer /captcha au navigateur.
 */
const CAPTCHA_TIMEOUT_S = 3;

/**
 * Requête HTTP vers le service captcha ; corps de la réponse, ou null si le
 * service est injoignable ou répond autre chose qu'un 2xx.
 */
function captcha_request(string $path, ?array $form = null): ?string
{
    $url = rtrim((string) env('CAPTCHA_URL', 'http://captcha.riz-goler.fr:8000'), '/') . $path;
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => CAPTCHA_TIMEOUT_S,
        CURLOPT_TIMEOUT => CAPTCHA_TIMEOUT_S,
    ]);
    if ($form !== null) {
        curl_setopt($ch, CURLOPT_POSTFIELDS, http_build_query($form));
    }
    $body = curl_exec($ch);
    $status = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    if ($body === false || $status < 200 || $status >= 300) {
        error_log('riz-goler: captcha ' . $path . ' en échec (HTTP ' . $status . ') ' . curl_error($ch));
        return null;
    }

    return $body;
}

/**
 * Nouveau défi : ['key' => clé à renvoyer avec le formulaire, 'image' => data URI PNG],
 * ou null si le service est indisponible.
 *
 * @return array{key: string, image: string}|null
 */
function captcha_new(): ?array
{
    $json = captcha_request('/captcha/api/new');
    $data = $json === null ? null : json_decode($json, true);
    $key = is_array($data) ? (string) ($data['key'] ?? '') : '';
    if (!preg_match('/^[a-f0-9]{16,64}$/', $key)) {
        return null;
    }

    $png = captcha_request('/captcha/img/image/' . $key . '/');
    if ($png === null || $png === '') {
        return null;
    }

    return ['key' => $key, 'image' => 'data:image/png;base64,' . base64_encode($png)];
}

/**
 * Vérifie la réponse du visiteur (usage unique côté service).
 * Renvoie un message d'erreur à afficher, ou null si le captcha est validé.
 */
function captcha_check(mixed $key, mixed $response): ?string
{
    $key = is_string($key) ? $key : '';
    $response = is_string($response) ? trim($response) : '';
    if ($response === '') {
        return "Recopie le code de l'image anti-robot.";
    }
    if (!preg_match('/^[a-f0-9]{16,64}$/', $key)) {
        return 'Captcha incorrect, réessaie avec la nouvelle image.';
    }

    $json = captcha_request('/captcha/verify', ['key' => $key, 'response' => $response]);
    if ($json === null) {
        return 'Vérification anti-robot indisponible, réessaie dans un instant.';
    }
    $data = json_decode($json, true);

    return is_array($data) && ($data['valid'] ?? false) === true
        ? null
        : 'Captcha incorrect, réessaie avec la nouvelle image.';
}

/**
 * Pages avec formulaire : un captcha neuf à chaque affichage, donc jamais
 * mis en cache (Varnish respecte no-store/private).
 */
function no_cache(): void
{
    header('Cache-Control: no-store, private');
}

function render(string $template, array $vars = []): void
{
    extract($vars, EXTR_SKIP);
    $staticBase = $staticBase ?? env('STATIC_BASE_URL', 'https://nfs.riz-goler.fr');

    require __DIR__ . '/../templates/layout-start.php';
    require __DIR__ . '/../templates/' . $template . '.php';
    require __DIR__ . '/../templates/layout-end.php';
}
