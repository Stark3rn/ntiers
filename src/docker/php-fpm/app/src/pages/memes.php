<?php

declare(strict_types=1);

/*
 * Memes : images envoyées par les visiteurs.
 * - fichier : écrit sur le partage NFS (MEMES_DIR, monté dans le pod), servi
 *   par l'Apache statique sous STATIC_BASE_URL/memes/<fichier> ;
 * - métadonnées (titre, auteur, fichier, date) : collection MongoDB "memes".
 */

const MEMES_MAX_BYTES = 8 * 1024 * 1024;
/** Types acceptés -> extension imposée (jamais celle fournie par le client). */
const MEMES_TYPES = [
    'image/jpeg' => 'jpg',
    'image/png' => 'png',
    'image/gif' => 'gif',
    'image/webp' => 'webp',
];

$errors = [];
$memes = [];
$serviceDown = false;
no_cache();
$memesDir = rtrim((string) env('MEMES_DIR', '/srv/static/memes'), '/');

[$manager, $ns] = mongo_collection('memes');

// Au-delà de post_max_size, PHP vide $_POST et $_FILES : sans ce test, la page
// demanderait un titre au lieu de signaler la taille.
$tooBig = $_SERVER['REQUEST_METHOD'] === 'POST' && !$_POST && !$_FILES
    && (int) ($_SERVER['CONTENT_LENGTH'] ?? 0) > 0;

if ($tooBig) {
    $errors[] = 'Image trop lourde : 8 Mo maximum.';
} elseif ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $title = trim((string) ($_POST['title'] ?? ''));
    $author = trim((string) ($_POST['author'] ?? ''));
    $file = $_FILES['image'] ?? null;

    if ($title === '') {
        $errors[] = 'Donne un titre à ton meme.';
    } elseif (mb_strlen($title) > 100) {
        $errors[] = 'Le titre fait 100 caractères maximum.';
    }
    if (mb_strlen($author) > 50) {
        $errors[] = 'Le pseudo fait 50 caractères maximum.';
    }
    // Vérifié avant toute écriture sur le NFS (défi à usage unique).
    $captchaError = captcha_check($_POST['captcha_key'] ?? '', $_POST['captcha_response'] ?? '');
    if ($captchaError !== null) {
        $errors[] = $captchaError;
    }

    $ext = null;
    if (!is_array($file) || ($file['error'] ?? UPLOAD_ERR_NO_FILE) === UPLOAD_ERR_NO_FILE) {
        $errors[] = 'Choisis une image.';
    } elseif (in_array($file['error'], [UPLOAD_ERR_INI_SIZE, UPLOAD_ERR_FORM_SIZE], true)
        || (int) $file['size'] > MEMES_MAX_BYTES) {
        $errors[] = 'Image trop lourde : 8 Mo maximum.';
    } elseif ($file['error'] !== UPLOAD_ERR_OK || !is_uploaded_file($file['tmp_name'])) {
        $errors[] = "L'envoi de l'image a échoué, réessaie.";
    } else {
        // Type réel lu dans le contenu, puis décodage de l'image : un fichier
        // renommé en .png ou un script déguisé est refusé.
        $mime = (new finfo(FILEINFO_MIME_TYPE))->file($file['tmp_name']) ?: '';
        $ext = MEMES_TYPES[$mime] ?? null;
        if ($ext === null || @getimagesize($file['tmp_name']) === false) {
            $errors[] = 'Formats acceptés : JPEG, PNG, GIF, WebP.';
            $ext = null;
        }
    }

    if (!$errors && $ext !== null) {
        $name = bin2hex(random_bytes(16)) . '.' . $ext;
        $target = $memesDir . '/' . $name;

        if (!is_dir($memesDir) || !move_uploaded_file($file['tmp_name'], $target)) {
            error_log('riz-goler: écriture du meme impossible dans ' . $memesDir);
            $serviceDown = true;
        } else {
            chmod($target, 0644);
            try {
                $bulk = new MongoDB\Driver\BulkWrite();
                $bulk->insert([
                    'title' => $title,
                    'author' => $author !== '' ? $author : 'Anonyme',
                    'file' => $name,
                    'createdAt' => new MongoDB\BSON\UTCDateTime(),
                ]);
                $manager->executeBulkWrite($ns, $bulk);

                // POST-redirect-GET : évite le double envoi au rechargement.
                header('Location: /memes');
                exit;
            } catch (MongoDB\Driver\Exception\Exception $e) {
                error_log('riz-goler: insertion meme échouée: ' . get_class($e) . ': ' . $e->getMessage());
                @unlink($target);
                $serviceDown = true;
            }
        }
    }
}

if (!$serviceDown) {
    try {
        $query = new MongoDB\Driver\Query([], ['sort' => ['createdAt' => -1], 'limit' => 60]);
        $cursor = $manager->executeQuery($ns, $query);
        $cursor->setTypeMap(['root' => 'array', 'document' => 'array', 'array' => 'array']);
        foreach ($cursor as $doc) {
            $file = (string) ($doc['file'] ?? '');
            // Défense en profondeur : seuls les noms générés ci-dessus sont affichés.
            if (!preg_match('/^[a-f0-9]{32}\.(jpg|png|gif|webp)$/', $file)) {
                continue;
            }
            $memes[] = [
                'title' => (string) ($doc['title'] ?? ''),
                'author' => (string) ($doc['author'] ?? 'Anonyme'),
                'file' => $file,
            ];
        }
    } catch (MongoDB\Driver\Exception\Exception $e) {
        error_log('riz-goler: lecture memes échouée: ' . get_class($e) . ': ' . $e->getMessage());
        $serviceDown = true;
    }
}

render('memes', [
    'memes' => $memes,
    'errors' => $errors,
    'serviceDown' => $serviceDown,
    'captcha' => captcha_new(),
    // Saisie conservée après une erreur (captcha mal recopié...).
    'old' => $errors ? array_map(static fn ($v) => is_string($v) ? $v : '', $_POST) : [],
]);
