<h1>Memes</h1>

<?php if ($serviceDown): ?>
  <p class="errors">Le service est temporairement indisponible, réessaie dans un instant.</p>
<?php endif; ?>

<?php if ($errors): ?>
  <ul class="errors">
    <?php foreach ($errors as $error): ?>
      <li><?= htmlspecialchars($error, ENT_QUOTES, 'UTF-8') ?></li>
    <?php endforeach; ?>
  </ul>
<?php endif; ?>

<form method="post" action="/memes" enctype="multipart/form-data" class="joke-form">
  <input type="text" name="title" maxlength="100" placeholder="Titre du meme" value="<?= htmlspecialchars((string) ($old['title'] ?? ''), ENT_QUOTES, 'UTF-8') ?>" required>
  <input type="file" name="image" accept="image/jpeg,image/png,image/gif,image/webp" required>
  <input type="text" name="author" maxlength="50" placeholder="Ton pseudo (optionnel)" value="<?= htmlspecialchars((string) ($old['author'] ?? ''), ENT_QUOTES, 'UTF-8') ?>">
  <?php require __DIR__ . '/captcha.php'; ?>
  <button type="submit"<?= $captcha ? '' : ' disabled' ?>>Poster</button>
</form>

<ul class="memes-grid">
  <?php foreach ($memes as $meme): ?>
    <li>
      <img src="<?= htmlspecialchars($staticBase . '/memes/' . $meme['file'], ENT_QUOTES, 'UTF-8') ?>"
           alt="<?= htmlspecialchars($meme['title'], ENT_QUOTES, 'UTF-8') ?>" loading="lazy">
      <p><?= htmlspecialchars($meme['title'], ENT_QUOTES, 'UTF-8') ?></p>
      <span class="author">— <?= htmlspecialchars($meme['author'], ENT_QUOTES, 'UTF-8') ?></span>
    </li>
  <?php endforeach; ?>
  <?php if (!$memes && !$serviceDown): ?>
    <li>Aucun meme pour l'instant. Poste le premier !</li>
  <?php endif; ?>
</ul>
