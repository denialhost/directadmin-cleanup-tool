package DCT;
use strict;
use warnings;
use Exporter qw(import);

our $VERSION = '0.2.0';
our @EXPORT_OK = qw(VERSION DAY MAX_ITEMS MAX_VISITED SCAN_SECONDS MAX_DELETE
  STEP_SECONDS STEP_ENTRIES MAX_RESULTS PAGE_SIZE BATCH_TTL
  EXCLUDED BACKUP_DIRS ARCHIVE ROTATED MAILBOXES);

use constant VERSION      => '0.2.0';
use constant DAY          => 86400;
use constant MAX_ITEMS    => 5000;
use constant MAX_VISITED  => 150_000;
use constant SCAN_SECONDS => 20;
use constant MAX_DELETE   => 250;
use constant STEP_SECONDS => 3;
use constant STEP_ENTRIES => 10_000;
use constant MAX_RESULTS  => 50_000;
use constant PAGE_SIZE    => 250;
use constant BATCH_TTL    => 3600;

our %EXCLUDED = map { $_ => 1 } qw(
  .ssh .gnupg .cpanel .cct .dct .cagefs .git node_modules vendor etc ssl
  mail imap .local .spamassassin .cl.selector .htpasswds tmp
);

our %BACKUP_DIRS = map { $_ => 1 } qw(
  backups backup updraft ai1wm-backups wpvividbackups backupbuddy_backups
);

our $ARCHIVE = qr/\.(?:tar(?:\.gz|\.bz2|\.xz)?|tgz|zip|sql(?:\.gz)?|wpress)$/i;
our $ROTATED = qr/^(?:error_log|access_log|error-log|access-log|.+\.log)(?:(?:[.-]\d[\d._-]*)?\.(?:gz|bz2|xz)|[.-]\d[\d._-]*)$/i;

# Nombres cortos IMAP (tras quitar INBOX.) → categoría del análisis general.
our %MAILBOXES = (
  spam                 => 'spam',
  junk                 => 'spam',
  bulk                 => 'spam',
  'junk e-mail'        => 'spam',
  'junk-email'         => 'spam',
  junkemail            => 'spam',
  'correo no deseado'  => 'spam',
  'correo-no-deseado'  => 'spam',
  correobasura         => 'spam',
  trash                => 'mail_trash',
  '.trash'             => 'mail_trash',
  '.junk'              => 'spam',
  '.spam'              => 'spam',
);

1;
