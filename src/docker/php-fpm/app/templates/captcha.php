<?php if ($captcha): ?>
<div class="captcha">
  <img src="<?= htmlspecialchars($captcha['image'], ENT_QUOTES, 'UTF-8') ?>" alt="Code anti-robot à recopier">
  <input type="hidden" name="captcha_key" value="<?= htmlspecialchars($captcha['key'], ENT_QUOTES, 'UTF-8') ?>">
  <input type="text" name="captcha_response" maxlength="10" autocomplete="off" placeholder="Recopie le code de l'image" required>
</div>
<?php else: ?>
  <p class="errors">Vérification anti-robot indisponible : l'envoi est désactivé pour le moment.</p>
<?php endif; ?>
