#!/bin/bash
# Safe Code for macOS. Single file. stdin on fd 3 keeps the YES prompt interactive.
set -eu
exec /usr/bin/perl - "$@" 3<&0 <<'SC_UNINSTALL_PERL'
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname basename);
use File::Path qw(make_path);
use Digest::SHA;
use JSON::PP;
use Encode qw(encode_utf8);
use POSIX qw(strftime);
use Fcntl qw(:mode);
$| = 1;
umask 0077;
my $home = $ENV{HOME} // die "缺少 HOME\n";
$ENV{PATH} = '/usr/bin:/bin:/usr/sbin:/sbin';
my $desk = "$home/Desktop";
my $first = "$desk/1_一鍵啟動_SafeCode(自動連動背景虛擬機).app";
my $preview = @ARGV && $ARGV[0] eq '--preview' ? shift @ARGV : '';
my $base = shift @ARGV;
die "請使用原本安裝 Safe Code 嘅帳戶執行，唔需要 sudo。\n" if $> == 0;
die "參數太多。\n" if @ARGV;
if (!defined $base) {
    my $link = readlink($first);
    my %roots = ("$home/SafeCode-VM" => 1);
    $roots{dirname($link)} = 1 if defined($link) && $link =~ m{^/.+/SafeCode-Launcher\.app$};
    my @found = grep { -f "$_/launcher-config.json" } keys %roots;
    die "搵唔到唯一安裝位置，可能已經移除。自訂位置請喺指令最後加安裝路徑。\n" unless @found == 1;
    $base = $found[0];
}
$base =~ s{/+$}{};
sub checked {
    my ($path) = @_;
    die "路徑唔安全或資料夾唔存在：$path\n"
        unless $path =~ m{^/} && $path ne '/' && $path !~ m{(?:^|/)\.\.?(?:/|$)|//|[\r\n]}
            && defined(abs_path($path)) && abs_path($path) eq $path && !-l $path;
}
sub read_small {
    my ($file) = @_;
    checked($file);
    die "檔案格式異常：$file\n" unless -f $file && -s $file < 1024*1024;
    open my $fh, '<:raw', $file or die "$file: $!\n";
    local $/; return scalar <$fh>;
}
sub write_text {
    my ($file,$text) = @_;
    open my $fh, '>:raw', $file or die "$file: $!\n";
    print {$fh} $text or die "寫入失敗：$!\n";
    close $fh or die "寫入失敗：$!\n";
}
sub names {
    my ($dir) = @_;
    opendir my $dh, $dir or die "無法讀取 $dir: $!\n";
    my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir $dh or die "$dir: $!\n";
    return @names;
}
checked($_) for ($home, $desk, $base);
die "請檢查安裝位置。\n" if $base eq $home || $base eq $desk || $base =~ m{^/[^/]+$};
my $ctl = "$base/lima/bin/limactl";
my $lima = "$base/lima-home";
my $vm = 'safecode-ubuntu';
my $conf = decode_json(read_small("$base/launcher-config.json"));
my $app = encode_utf8($conf->{safeCodeApp} // '');
die "安裝記錄同實際路徑唔一致，已停止。\n"
    unless encode_utf8($conf->{limaHome}) eq $lima && encode_utf8($conf->{limactlPath}) eq $ctl
        && $conf->{instanceName} eq $vm && ($app eq '/Applications/Safe Code.app' || $app eq "$home/Applications/Safe Code.app");
checked($_) for ($ctl, $lima, "$lima/$vm", "$lima/$vm/lima.yaml");
die "搵唔到專用虛擬機磁碟或 limactl。\n" unless -x $ctl && grep {
    -f "$lima/$vm/$_" && !-l "$lima/$vm/$_" && (-s "$lima/$vm/$_" > 1024*1024 || /^(diffdisk|basedisk|disk\.img)$/)
} names("$lima/$vm");
die "安裝目錄唔屬於目前用戶。\n" if (stat($ctl))[4] != $> || (stat($base))[4] != $>;
die "發現另一部 Lima 虛擬機，請先檢查安裝目錄。\n"
    if grep { $_ ne $vm && -f "$lima/$_/lima.yaml" } names($lima);
die "無法識別 Safe Code.app。\n" if -e $app && (!-f "$app/Contents/MacOS/SafeCode"
    || read_small("$app/Contents/Info.plist") !~ m{<string>org\.safecode\.desktop</string>});
my @jobs;
sub add_item {
    my ($path,$rel,$link) = @_;
    return unless -e $path || -l $path;
    $link ? checked(dirname($path)) : checked($path);
    die "安裝位置同桌面重疊。\n" if index("$desk/","$path/") == 0;
    for my $other (@jobs) {
        die "安裝位置重疊。\n" if index("$path/","$other->[0]/") == 0 || index("$other->[0]/","$path/") == 0;
    }
    die "無權移除 $path，請檢查權限。\n" unless -w dirname($path);
    push @jobs, [$path,$rel];
}
add_item("$base/Shared",'Shared');
for my $part ('lima-home','lima','safecode-ubuntu.yaml','SafeCode-Launcher.app','stage/tunnelbin','stage/tunnelcfg',
              'VPS_Node_Backup/vless_link.txt','cache/WindowsApp.pkg') {
    add_item("$base/$part","Recovery/Install/$part");
}
for my $dir ('cache','VPS_Node_Backup') {
    next unless -d "$base/$dir";
    checked("$base/$dir");
    for my $n (names("$base/$dir")) {
        next unless $dir eq 'cache' ? $n =~ /^(?:lima-2\.3\.0-Darwin-(?:arm64|x86_64)\.tar\.gz|SafeCode-Beta-0\.4\.4\.2-macOS-(?:arm64|x64)\.dmg|sing-box-1\.14\.4-linux-(?:arm64|amd64)\.tar\.gz|mihomo-linux-(?:arm64|amd64-compatible)-v1\.19\.34\.gz)$/
                                      : $n =~ /^before-26000\.[a-zA-Z0-9]{6}$/;
        add_item("$base/$dir/$n","Recovery/Install/$dir/$n");
    }
}
add_item($app,'Recovery/Program/Safe Code.app');
for my $part ('Preferences/org.safecode.desktop.plist','Caches/org.safecode.desktop',
              'Saved Application State/org.safecode.desktop.savedState','WebKit/org.safecode.desktop',
              'Application Support/org.safecode.desktop','HTTPStorages/org.safecode.desktop') {
    add_item("$home/Library/$part","Recovery/Library/$part");
}
my %links = (
    $first => "$base/SafeCode-Launcher.app",
    "$desk/VM共享資料夾(與虛擬機互傳檔案)" => "$base/Shared",
    "$desk/4_安裝_微軟遠端桌面_WindowsApp.pkg" => "$base/cache/WindowsApp.pkg"
);
for my $p (sort keys %links) {
    add_item($p,'Recovery/Desktop/'.basename($p),1) if -l $p && readlink($p) eq $links{$p};
}
my %markers = (
    '2_立即暫停背景虛擬機(釋放記憶體).command' => "$base/SafeCode-Launcher.app",
    '3_一鍵安裝或升級_CloudCLI網頁版.command' => 'B64_VM_PASS=',
    '5_虛擬機急救_強制重啟並檢查.command' => $lima,
    '6_免SafeCode直接打開CloudCLI網頁.command' => $lima,
    'SafeCode_連線資訊.txt' => '=== Safe Code (macOS',
    'Uninstall Safe Code.command' => 'SC_UNINSTALL_PERL'
);
for my $n (sort keys %markers) {
    my $p = "$desk/$n";
    add_item($p,"Recovery/Desktop/$n") if -f $p && !-l $p && index(read_small($p),$markers{$n}) >= 0;
}
add_item("$base/launcher-config.json",'Recovery/Install/launcher-config.json');
print "安裝位置：$base\n備份位置：$desk/SafeCode-Backup-Mac-日期時間\n";
print "會備份並移除本機 Safe Code、專用虛擬機、Shared、設定同相關桌面捷徑。保留 Windows App 同遠端 VPS。\n";
print "備份包括虛擬硬碟、密碼同私人資料。如果桌面有雲端同步，請先暫停同步。唔好將備份傳俾其他人。\n";
if ($preview) { print "$_->[0]\n" for @jobs; exit 0 }
sub check_closed {
    open my $pr, '-|','/usr/bin/pgrep','-x','Safe Code|SafeCode|SafeCode-Launcher' or die "無法檢查 Safe Code。\n";
    my @matches = <$pr>;
    close $pr;
    my $status = $?;
    die "請儲存工作，按 Command + Q 完全退出 Safe Code 同啟動器再試。\n" unless $status == 256;
}
check_closed();
open my $answer, '<&=3' or die "無法讀取確認指令。\n";
print "儲存好工作後輸入 YES 繼續，直接按 Enter 取消：";
my $reply = <$answer> // '';
if ($reply !~ /^YES\r?\n?$/) { print "已取消，無移除任何檔案。\n"; exit 0 }
$ENV{LIMA_HOME} = $lima;
$ENV{PATH} = "$base/lima/bin:$ENV{PATH}";
sub vm_state {
    open my $fh, '-|', $ctl, 'list','--format','{{.Name}}={{.Status}}' or die "無法讀取虛擬機狀態。\n";
    my @lines = <$fh>;
    close $fh or die "未能確認虛擬機狀態。\n";
    die "未能識別唯一嘅 Safe Code 虛擬機。\n" unless @lines == 1 && $lines[0] =~ /^safecode-ubuntu=(Running|Stopped)\s*$/;
    return $1;
}
if (vm_state() eq 'Running') {
    print "正在正常關閉 SafeCode-Ubuntu…\n";
    system($ctl,'stop',$vm) == 0 or die "未能正常關閉虛擬機。請先喺 Ubuntu 關機。\n";
}
die "虛擬機仲運行緊。\n" unless vm_state() eq 'Stopped';
my $id = strftime('%Y%m%d-%H%M%S',localtime) . "-$$";
my $final = "$desk/SafeCode-Backup-Mac-$id";
my $tmp = "$final.incomplete";
die "備份路徑重複。\n" if -e $final || -l $final;
mkdir($tmp,0700) or die "未能建立桌面備份，請允許 Terminal 存取桌面。$!\n";
checked($tmp);
sub walk {
    my ($p,$rel,$rows,$dev) = @_;
    my @s = lstat $p or die "無法讀取 $p: $!\n";
    die "唔會移除其他掛載磁碟：$p\n" if defined $dev && $s[0] != $dev;
    my $type = S_ISDIR($s[2]) ? 'dir' : S_ISREG($s[2]) ? 'file' : S_ISLNK($s[2]) ? 'link' : '';
    die "發現未關閉嘅通訊檔或特殊檔案：$p\n" unless $type;
    push @$rows, [$p,$rel,$type,$s[0],$s[1],$s[7],$s[9]];
    if ($type eq 'dir') {
        walk("$p/$_","$rel/$_",$rows,$s[0]) for names($p);
    }
}
sub digest {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "$file: $!\n";
    my $sha = Digest::SHA->new(256)->addfile($fh);
    close $fh or die "$file: $!\n";
    return $sha->hexdigest;
}
my @before;
for my $j (@jobs) { walk(@$j,\@before,undef) }
print "[1/3] 複製到 $tmp\n請勿重開程式或關閉視窗。\n";
for my $j (@jobs) {
    my ($src,$rel) = @$j;
    my $dst = "$tmp/$rel";
    make_path(dirname($dst),{mode => 0700});
    checked(dirname($dst));
    if (-l $src) {
        symlink(readlink($src),$dst) or die "無法備份捷徑：$!\n";
    } else {
        # cp -c uses clonefile on APFS, including sparse VM disk images.
        system('/bin/cp','-cRpP',$src,$dst) == 0 or die "複製失敗，請檢查桌面剩餘空間同權限。原檔未移除。\n";
    }
}
print "[2/3] 正在逐個檔案核對 SHA-256，大型虛擬硬碟需時較長。\n";
my @manifest;
for my $e (@before) {
    my ($p,$r,$type) = @$e;
    my $to = "$tmp/$r";
    my $hash = '-';
    if ($type eq 'link') {
        die "捷徑核對失敗：$r\n" unless -l $to && -l $p && readlink($to) eq readlink($p);
    } else {
        checked($p); checked($to);
        if ($type eq 'file') {
            die "備份唔完整：$r\n" unless -f $to && -f $p && -s $to == $e->[5];
            $hash = digest($to);
            die "SHA-256 核對失敗：$r\n" unless $hash eq digest($p);
        } else { die "缺少資料夾：$r\n" unless -d $to }
    }
    push @manifest, join("\t",$hash,$type,$r,$p)."\n";
}
write_text("$tmp/SHA256.tsv",join('',@manifest));
write_text("$tmp/請先閱讀.txt",<<'NOTE');
Shared 係主機共享資料夾，檔案可以直接打開。如原本無呢個資料夾，備份亦唔會有。
只存喺 Ubuntu 嘅 project 喺 Recovery/Install/lima-home/safecode-ubuntu 嘅磁碟內。
還原時請用整份備份嘅副本，按 SHA256.tsv 記錄嘅安裝位置還原，先確認原路徑未有新資料。
Recovery 可能含登入及連線資料，請妥善保存。請勿直接執行備份內嘅程式或捷徑。
NOTE
check_closed();
die "虛擬機已重開，已停止移除。\n" unless vm_state() eq 'Stopped';
my @now;
for my $j (@jobs) { walk(@$j,\@now,undef) }
die "備份期間檔案數量有變。\n" unless @before == @now;
for my $i (0..$#before) {
    die "備份期間來源有變，未有移除檔案。\n" unless join("\0",@{$before[$i]}) eq join("\0",@{$now[$i]});
}
rename($tmp,$final) or die "未能完成備份：$!\n";
print "[3/3] 備份已核對：$final\n";
# Only unlink inventoried entries. Never follow links or recursively purge a root.
my $last = pop @before; # Keep the original launcher config until all other files are removed.
for my $e ((reverse @before), $last) {
    my ($path,$rel,$kind,$dev,$inode,$size,$stamp) = @$e;
    checked(dirname($path));
    my @s = lstat $path;
    die "來源有變，移除未完成。請保留 $final\n" unless @s && $s[0] == $dev && $s[1] == $inode
        && ($kind eq 'dir' || ($size == $s[7] && $stamp == $s[9])) && lstat("$final/$rel");
    if ($kind eq 'dir') { rmdir($path) or die "已保留備份，無法移除 $path: $!\n" }
    else { unlink($path) or die "已保留備份，無法移除 $path: $!\n" }
}
for my $d ("$base/cache","$base/stage","$base/VPS_Node_Backup",$base) {
    next if !-d $d || -l $d;
    checked($d);
    rmdir($d) if !names($d);
}
write_text("$final/DONE.txt","Safe Code backup and removal finished.\n");
print "備份及解除安裝完成：$final\n";
SC_UNINSTALL_PERL
