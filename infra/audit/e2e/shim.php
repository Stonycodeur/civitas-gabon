<?php
// Mini-simulation de Laravel : JUSTE assez pour exécuter le vrai code des contrôleurs contre la vraie base (PDO pgsql, requêtes natives comme Laravel).
// Ce n'est PAS Laravel : le routage, les intergiciels, Eloquent, Blade et la validation complète ne sont pas simulés.
namespace Illuminate\Http {
    class ValidationException extends \Exception { public array $errors = []; }
    class JsonResponse { public function __construct(public $data = null, public int $status = 200) {} public function status() { return $this->status; } public function header($k, $v) { return $this; } }
    class Response { public $callback = null; public function __construct(public $content = '', public int $status = 200) {} public function header($k, $v) { return $this; } public function status() { return $this->status; } }
    class RedirectResponse { public $flash = []; public $errors = []; public $cookies = []; public function __construct(public string $url) {} public function with($k, $v = null) { $this->flash[$k] = $v; return $this; } public function withErrors($e) { $this->errors = $e; return $this; } public function withInput() { return $this; } public function withCookie($c) { $this->cookies[] = $c; return $this; } public function status() { return 302; } }
    class ViewResponse { public function __construct(public string $name, public array $data) {} public function status() { return 200; } }
    class ResponseFactory {
        public function json($d, $s = 200) { return new JsonResponse($d, $s); }
        public function noContent() { return new JsonResponse(null, 204); }
        public function streamDownload($cb, $name = null, $h = []) { $r = new Response('', 200); $r->callback = $cb; return $r; }
    }
    class Headers { public function __construct(public array $h = []) {} public function get($k) { return $this->h[strtolower($k)] ?? null; } }
    class Bag { public function __construct(public array $a = []) {} public function get($k) { return $this->a[$k] ?? null; } }
    class UploadedFile { public function __construct(public string $path, public string $mime) {} public function getRealPath() { return $this->path; } public function getClientMimeType() { return $this->mime; } }
    class Request {
        public Headers $headers; public Bag $attributes; public $user = null;
        public function __construct(public array $input = [], array $headers = [], public array $cookies = [], public array $files = [], public string $body = '') { $this->headers = new Headers(array_change_key_case($headers)); $this->attributes = new Bag(); }
        public function user() { return $this->user; }
        public function header($k, $d = null) { return $this->headers->get($k) ?? $d; }
        public function ip() { return '127.0.0.1'; } public function userAgent() { return 'e2e'; } public function bearerToken() { return null; }
        public function route() { return null; } public function getContent() { return $this->body; }
        public function input($k = null, $d = null) { return $k === null ? $this->input : ($this->input[$k] ?? $d); }
        public function query($k = null, $d = null) { return $this->input($k, $d); }
        public function all() { return $this->input; } public function has($k) { return array_key_exists($k, $this->input); }
        public function filled($k) { return isset($this->input[$k]) && $this->input[$k] !== ''; }
        public function boolean($k) { return filter_var($this->input[$k] ?? false, FILTER_VALIDATE_BOOLEAN); }
        public function file($k) { return $this->files[$k] ?? null; } public function cookie($k) { return $this->cookies[$k] ?? null; }
        public function session() { return \Session::store(); }
        public function validate(array $rules, array $messages = []) { return \Rules::validate($this->input + $this->files, $rules, true); }
    }
}
namespace Illuminate\Routing { class Controller {} }
namespace Illuminate\Auth { class GenericUser { public function __construct(public array $attributes) {} public function __get($k) { return $this->attributes[$k] ?? null; } } }
namespace Illuminate\Database {
    class QueryException extends \Exception { public $errorInfo; public function __construct(\PDOException $e) { parent::__construct($e->getMessage()); $this->errorInfo = $e->errorInfo; } }
    class Conn {
        public function __construct(private \PDO $pdo) {}
        public function transaction(callable $f) { $this->pdo->beginTransaction(); try { $r = $f($this); $this->pdo->commit(); return $r; } catch (\Throwable $e) { $this->pdo->rollBack(); throw $e; } }
        public function statement($s, $b = []) { \Illuminate\Support\Facades\DB::run($this->pdo, $s, $b); return true; }
        public function insert($s, $b = []) { \Illuminate\Support\Facades\DB::run($this->pdo, $s, $b); return true; }
    }
}
namespace Illuminate\Support\Facades {
    class DB {
        public static \PDO $pdo; public static ?\PDO $audit = null; public static array $dsn = [];
        public static function connect(array $o) { self::$dsn = $o; self::$pdo = self::open(); self::$audit = null; }
        private static function open(): \PDO { $o = self::$dsn; return new \PDO("pgsql:host={$o['host']};dbname={$o['db']}", $o['user'], $o['pw'], [\PDO::ATTR_ERRMODE => \PDO::ERRMODE_EXCEPTION, \PDO::ATTR_EMULATE_PREPARES => false, \PDO::ATTR_DEFAULT_FETCH_MODE => \PDO::FETCH_OBJ]); }
        public static function run(\PDO $pdo, string $sql, array $b = []) {
            try {
                $st = $pdo->prepare($sql); $i = 1;
                foreach ($b as $v) { if ($v === true || $v === false) $v = (int) $v; $t = is_int($v) ? \PDO::PARAM_INT : (is_resource($v) ? \PDO::PARAM_LOB : \PDO::PARAM_STR); $st->bindValue($i++, is_object($v) && method_exists($v, '__toString') ? (string) $v : $v, $v === null ? \PDO::PARAM_NULL : $t); }
                $st->execute(); return $st;
            } catch (\PDOException $e) { throw new \Illuminate\Database\QueryException($e); }
        }
        public static function select($s, $b = []) { return self::run(self::$pdo, $s, $b)->fetchAll(); }
        public static function selectOne($s, $b = []) { $r = self::select($s, $b); return $r[0] ?? null; }
        public static function insert($s, $b = []) { self::run(self::$pdo, $s, $b); return true; }
        public static function update($s, $b = []) { return self::run(self::$pdo, $s, $b)->rowCount(); }
        public static function beginTransaction() { self::$pdo->beginTransaction(); } public static function commit() { self::$pdo->commit(); } public static function rollBack() { if (self::$pdo->inTransaction()) self::$pdo->rollBack(); }
        public static function transactionLevel() { return self::$pdo->inTransaction() ? 1 : 0; }
        public static function connection($n = null) { if ($n === 'audit') { if (self::$audit === null) { self::$audit = self::open(); self::$audit->exec("SET lock_timeout = '3s'"); } return new \Illuminate\Database\Conn(self::$audit); } return new \Illuminate\Database\Conn(self::$pdo); }
    }
    class Hash { public static function make($v) { return password_hash($v, PASSWORD_ARGON2ID); } public static function check($v, $h) { return password_verify($v, $h); } }
    class Crypt {
        private static function key() { return hash('sha256', 'e2e-app-key', true); }
        public static function encryptString($v) { $iv = random_bytes(12); $ct = openssl_encrypt($v, 'aes-256-gcm', self::key(), OPENSSL_RAW_DATA, $iv, $tag); return base64_encode($iv.$tag.$ct); }
        public static function decryptString($v) { $b = base64_decode($v); return openssl_decrypt(substr($b, 28), 'aes-256-gcm', self::key(), OPENSSL_RAW_DATA, substr($b, 0, 12), substr($b, 12, 16)); }
    }
    class Cache { private static array $c = []; public static function add($k, $v, $ttl = 0) { if (isset(self::$c[$k])) return false; self::$c[$k] = $v; return true; } public static function forget($k) { unset(self::$c[$k]); } }
    class Validator { public static function make(array $d, array $rules) { $errs = \Rules::validate($d, $rules, false); return new class($errs) { public function __construct(private array $e) {} public function fails() { return (bool) $this->e; } }; } }
    class Route { public static function __callStatic($n, $a) { return new class { public function __call($n, $a) { return $this; } }; } }
}
namespace Illuminate\Support { class Str {
    public static function uuid() { $d = random_bytes(16); $d[6] = chr(ord($d[6]) & 0x0f | 0x40); $d[8] = chr(ord($d[8]) & 0x3f | 0x80); return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split(bin2hex($d), 4)); }
    public static function password($n = 20) { return bin2hex(random_bytes($n)); } public static function random($n = 16) { return substr(bin2hex(random_bytes($n)), 0, $n); } } }
namespace PragmaRX\Google2FA { class Google2FA { public function generateSecretKey() { return strtoupper(substr(bin2hex(random_bytes(10)), 0, 16)); } public function getQRCodeUrl($a, $b, $c) { return "otpauth://totp/$b?secret=$c"; } public function verifyKey($s, $c, $w = 1) { return true; } } }
namespace {
    class Session { public static function store() { return new class { public function get($k, $d = null) { return $_SESSION[$k] ?? $d; } public function put($k, $v) { $_SESSION[$k] = $v; } public function forget($k) { unset($_SESSION[$k]); } public function has($k) { return isset($_SESSION[$k]); } public function flush() { $_SESSION = []; } }; } }
    function config($k = null, $d = null) { static $c = null; $c ??= ['civitas' => require __DIR__.'/../../../backend/config/civitas.php', 'app' => ['name' => 'CIVITAS', 'url' => 'https://civitas.test']]; $p = explode('.', $k); $v = $c; foreach ($p as $x) { if (!is_array($v) || !array_key_exists($x, $v)) return $d; $v = $v[$x]; } return $v; }
    function env($k, $d = null) { $v = getenv($k); return $v === false ? $d : $v; }
    function storage_path($p = '') { return ($_ENV['E2E_STORAGE'] ?? sys_get_temp_dir().'/civitas-e2e').'/'.ltrim($p, '/'); }
    function app() { return new class { public function environment($e = null) { return $e === null ? 'testing' : $e === 'testing'; } }; }
    function response($c = null, $s = 200) { if (func_num_args() === 0) return new \Illuminate\Http\ResponseFactory(); return new \Illuminate\Http\Response($c, $s); }
    function back() { return new \Illuminate\Http\RedirectResponse('back'); } function redirect($u = '/') { return new \Illuminate\Http\RedirectResponse($u); }
    function view($n, $d = []) { return new \Illuminate\Http\ViewResponse($n, $d); } function cookie(...$a) { if (!$a) return new class { public function forget($n, $p = '/') { return ['forget', $n, $p]; } }; return $a; }
    function session($k = null, $d = null) { if ($k === null) return \Session::store(); return $_SESSION[$k] ?? $d; }
    function now() { return new class { public function lt($t) { return time() < strtotime((string) $t); } public function gt($t) { return time() > strtotime((string) $t); } public function __toString() { return gmdate('Y-m-d H:i:s'); } }; }
    final class Rules {
        private static function get(array $d, string $p) { $v = $d; foreach (explode('.', $p) as $x) { if (!is_array($v) || !array_key_exists($x, $v)) return [false, null]; $v = $v[$x]; } return [true, $v]; }
        public static function validate(array $data, array $rules, bool $throw) {
            $errs = []; $out = [];
            foreach ($rules as $field => $rule) {
                $rs = is_array($rule) ? array_map(fn ($r) => is_string($r) ? $r : 'object', $rule) : explode('|', $rule);
                if (str_contains($field, '*')) continue;
                [$has, $v] = self::get($data, $field); $empty = !$has || $v === null || $v === '' || $v === [];
                $nullable = in_array('nullable', $rs, true) || in_array('sometimes', $rs, true);
                foreach ($rs as $r) { if ($r === 'required' && $empty) $errs[$field][] = 'required'; if (str_starts_with($r, 'required_with:') && $empty && !self::get($data, substr($r, 14))[1] === null) { } }
                if ($empty) continue;
                foreach ($rs as $r) {
                    [$n, $arg] = array_pad(explode(':', $r, 2), 2, null);
                    if (is_array($v) && in_array($n, ['in', 'regex', 'date_format', 'uuid', 'email', 'integer', 'numeric', 'boolean', 'before_or_equal', 'after_or_equal', 'size'], true)) { $errs[$field][] = $n; continue; }
                    $bad = match ($n) {
                        'string' => !is_string($v), 'integer' => filter_var($v, FILTER_VALIDATE_INT) === false, 'numeric' => !is_numeric($v), 'array' => !is_array($v), 'boolean' => !in_array($v, [true, false, 0, 1, '0', '1', 'true', 'false'], true),
                        'uuid' => !is_string($v) || !preg_match('/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i', $v), 'email' => !filter_var($v, FILTER_VALIDATE_EMAIL), 'accepted' => !in_array($v, [true, 1, '1', 'on', 'yes', 'true'], true),
                        'in' => !in_array((string) $v, explode(',', $arg), true), 'max' => is_string($v) ? mb_strlen($v) > (int) $arg : (is_numeric($v) ? $v > (float) $arg : (is_array($v) ? count($v) > (int) $arg : false)),
                        'min' => is_string($v) && !is_numeric($v) ? mb_strlen($v) < (int) $arg : (is_numeric($v) ? $v < (float) $arg : (is_array($v) ? count($v) < (int) $arg : false)),
                        'between' => is_numeric($v) && ($v < (float) explode(',', $arg)[0] || $v > (float) explode(',', $arg)[1]), 'size' => is_string($v) && mb_strlen($v) != (int) $arg,
                        'date_format' => !($d = \DateTime::createFromFormat($arg, (string) $v)) || $d->format($arg) !== (string) $v, 'regex' => !preg_match($arg, (string) $v),
                        'before_or_equal' => $arg === 'today' && is_string($v) && strtotime($v) > strtotime('today'), 'after_or_equal' => is_string($v) && strtotime($arg) && strtotime($v) < strtotime($arg), 'timezone' => false,
                        default => false,
                    };
                    if ($bad) $errs[$field][] = $n;
                }
            }
            if ($errs && $throw) { $e = new \Illuminate\Http\ValidationException('Validation: '.json_encode($errs)); $e->errors = $errs; throw $e; }
            if ($throw) { foreach (array_keys($rules) as $f) { $top = explode('.', $f)[0]; if (str_contains($top, '*')) continue; if (array_key_exists($top, $data)) $out[$top] = $data[$top]; } return $out; }
            return $errs;
        }
    }
    spl_autoload_register(function ($c) { if (str_starts_with($c, 'App\\')) { $f = __DIR__.'/../../../backend/app/'.str_replace('\\', '/', substr($c, 4)).'.php'; if (is_file($f)) require $f; } });
}
