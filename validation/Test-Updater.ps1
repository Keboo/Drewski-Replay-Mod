[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=(Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
if (Test-Path -LiteralPath (Join-Path $root 'Drewski Replay Tools.exe.config')) {
    throw 'Rebuild the app: the executable config should no longer be generated.'
}
$framework=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$work=Join-Path ([IO.Path]::GetTempPath()) ('Drewski-updater-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
try {
    $source=Join-Path $work 'UpdaterChecks.cs'
    [IO.File]::WriteAllText($source,@'
using System;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Reflection;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Threading;
using Drewski.Replay;
using Velopack;
using Velopack.Locators;
using Velopack.Logging;
using Velopack.Sources;

internal static class UpdaterChecks {
    sealed class Feed : IUpdateSource {
        public VelopackAsset Asset;
        public Action OnDownload;
        public Task<VelopackAssetFeed> GetReleaseFeed(IVelopackLogger log,string appId,string channel,Guid? stagingId,VelopackAsset latestLocalRelease) {
            return Task.FromResult(new VelopackAssetFeed {Assets=Asset==null ? new VelopackAsset[0] : new[]{Asset}});
        }
        public Task DownloadReleaseEntry(IVelopackLogger log,VelopackAsset asset,string path,Action<int> progress,CancellationToken cancel) {
            OnDownload();
            throw new IOException("Fixture download failure.");
        }
    }
    static readonly BindingFlags PrivateInstance=BindingFlags.NonPublic|BindingFlags.Instance;
    static object Field(Studio window,string name) {return typeof(Studio).GetField(name,PrivateInstance).GetValue(window);}
    static void Wait(Task task) {
        if(!task.IsCompleted) {
            var dispatcher=Dispatcher.CurrentDispatcher;
            var frame=new DispatcherFrame();
            task.ContinueWith(delegate {dispatcher.BeginInvoke(new Action(delegate {frame.Continue=false;}));});
            Dispatcher.PushFrame(frame);
        }
        task.GetAwaiter().GetResult();
    }
    static void CheckLink(Studio window,bool visible) {
        var notes=(TextBlock)Field(window,"releaseNotes");
        var link=(Hyperlink)Field(window,"releaseNotesLink");
        if(notes.Visibility!=(visible ? Visibility.Visible : Visibility.Collapsed))
            throw new InvalidOperationException("Incorrect release notes visibility.");
        if(!visible) {
            if(link.NavigateUri!=null)throw new InvalidOperationException("Hidden release notes still have a destination.");
            return;
        }
        if(link.NavigateUri==null || link.NavigateUri.AbsoluteUri!=AppUpdates.RepositoryUrl+"/releases/latest")
            throw new InvalidOperationException("Release notes do not target the stable GitHub release.");
        if(new TextRange(link.ContentStart,link.ContentEnd).Text!="release notes")
            throw new InvalidOperationException("Incorrect hyperlink label.");
        var panel=(StackPanel)notes.Parent;
        int index=panel.Children.IndexOf(notes);
        if(index==0 || panel.Children[index-1]!=Field(window,"updateStatus") || panel.Children[index+1]!=Field(window,"updateAction"))
            throw new InvalidOperationException("Release notes must appear below the update text and above its action.");
    }
    static void CheckReleaseNotes(string work) {
        var asset=new VelopackAsset {
            PackageId="DrewskiReplayTools",Version=new SemanticVersion(2,0,0),Type=VelopackAssetType.Full,
            FileName="DrewskiReplayTools-2.0.0-full.nupkg",SHA1=new string('0',40),Size=1
        };
        var feed=new Feed();
        var window=new Studio();
        try {
            CheckLink(window,false);
            var locator=new TestVelopackLocator(asset.PackageId,"1.0.0",work,null);
            var manager=new UpdateManager(feed,null,locator);
            var refresh=typeof(Studio).GetMethod("RefreshUpdates",PrivateInstance);
            string updateLog="";
            var updates=new AppUpdates(manager,delegate {return false;},delegate {refresh.Invoke(window,null);},delegate(string message) {updateLog=message;});
            typeof(Studio).GetField("updates",PrivateInstance).SetValue(window,updates);
            Wait(updates.StartAsync());CheckLink(window,false);
            feed.Asset=asset;
            Wait(updates.CheckAsync());CheckLink(window,true);
            bool downloadObserved=false;
            feed.OnDownload=delegate {
                window.Dispatcher.Invoke(new Action(delegate {
                    CheckLink(window,true);
                    if(((Button)Field(window,"updateAction")).IsEnabled)
                        throw new InvalidOperationException("Download action should be disabled while downloading.");
                    downloadObserved=true;
                }));
            };
            Wait(updates.ActAsync());
            if(!downloadObserved)throw new InvalidOperationException("Release notes were not usable during download. "+updateLog);
            if(!updates.HasError)throw new InvalidOperationException("Expected the fixture download to fail.");
            CheckLink(window,true);
        } finally {window.Close();}
        window=new Studio();
        try {
            var locator=new TestVelopackLocator(asset.PackageId,"1.0.0",work,work,work,Path.Combine(work,"Update.exe"),"win",null,asset,null);
            var manager=new UpdateManager(new Feed(),null,locator);
            var refresh=typeof(Studio).GetMethod("RefreshUpdates",PrivateInstance);
            var updates=new AppUpdates(manager,delegate {return true;},delegate {refresh.Invoke(window,null);},delegate {});
            typeof(Studio).GetField("updates",PrivateInstance).SetValue(window,updates);
            Wait(updates.StartAsync());
            if(updates.ButtonText!="Restart & apply")throw new InvalidOperationException("Expected a pending restart.");
            CheckLink(window,true);
            Wait(updates.ActAsync());CheckLink(window,true);
        } finally {window.Close();}
        Console.WriteLine("PASS: Release notes visibility, placement and destination across update states.");
    }
    static void CheckPortableToolkit(string work) {
        string root=Path.Combine(work,"portable-layout"),current=Path.Combine(root,"current");
        Directory.CreateDirectory(current);
        string support=Path.Combine(current,"Support","producer");
        Directory.CreateDirectory(support);
        File.WriteAllText(Path.Combine(support,"Convert-Replay.ps1"),"version one");
        if(Paths.PreparePortableToolkit(current)!=current || !Directory.Exists(support))
            throw new InvalidOperationException("Installed app contents must not be relocated.");
        File.WriteAllText(Path.Combine(root,".portable"),"");
        File.WriteAllText(Path.Combine(current,"sq.version"),"manifest");
        File.WriteAllText(Path.Combine(current,"Drewski Replay Tools.exe"),"app");
        File.WriteAllText(Path.Combine(root,"Drewski Replay Tools.exe"),"launcher");
        File.WriteAllText(Path.Combine(current,"Velopack.dll"),"assembly");
        File.WriteAllText(Path.Combine(current,"Start here.txt"),"guide");
        if(Paths.PreparePortableToolkit(current)!=root || Directory.Exists(Path.Combine(current,"Support")) ||
            File.ReadAllText(Path.Combine(root,"Support","producer","Convert-Replay.ps1"))!="version one" ||
            File.ReadAllText(Path.Combine(root,"Drewski Replay Tools.exe"))!="launcher" ||
            !File.Exists(Path.Combine(current,"Velopack.dll")) || !File.Exists(Path.Combine(current,"sq.version")) ||
            !File.Exists(Path.Combine(root,"Velopack.dll")) || File.Exists(Path.Combine(current,"Start here.txt")))
            throw new InvalidOperationException("Portable assets must move to the toolkit root without changing its app runtime or launcher.");
        File.WriteAllText(Path.Combine(root,"Support","user-settings.txt"),"keep");
        Directory.CreateDirectory(support);
        File.WriteAllText(Path.Combine(support,"Convert-Replay.ps1"),"version two");
        Paths.PreparePortableToolkit(current);
        if(File.ReadAllText(Path.Combine(root,"Support","producer","Convert-Replay.ps1"))!="version two" ||
            File.ReadAllText(Path.Combine(root,"Support","user-settings.txt"))!="keep")
            throw new InvalidOperationException("Updates must refresh root assets without deleting unrelated user files.");
        File.Delete(Path.Combine(root,"Start here.txt"));
        Directory.CreateDirectory(Path.Combine(root,"Start here.txt"));
        File.WriteAllText(Path.Combine(current,"Start here.txt"),"updated guide");
        bool failed=false;
        try {Paths.PreparePortableToolkit(current);} catch(IOException) {failed=true;} catch(UnauthorizedAccessException) {failed=true;}
        if(!failed || !File.Exists(Path.Combine(current,"Start here.txt")))
            throw new InvalidOperationException("Promotion failures must surface and leave source assets available for retry.");
        Directory.Delete(Path.Combine(root,"Start here.txt"));
        Paths.PreparePortableToolkit(current);
        Paths.PreparePortableToolkit(current);
        if(File.ReadAllText(Path.Combine(root,"Start here.txt"))!="updated guide")
            throw new InvalidOperationException("Portable asset promotion must be retryable and idempotent.");
        Console.WriteLine("PASS: Portable assets stay at root after updates; installed paths, runtime, user files and retryable errors are preserved.");
    }
    [STAThread]
    public static int Main() {
        try {
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext());
            CheckPortableToolkit(AppDomain.CurrentDomain.BaseDirectory);
            CheckReleaseNotes(AppDomain.CurrentDomain.BaseDirectory);
            using(var rsa=RSA.Create()) {
                rsa.KeySize=2048;
                var certificateRequest=new CertificateRequest("CN=localhost",rsa,HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1);
                using(var generated=certificateRequest.CreateSelfSigned(DateTimeOffset.Now.AddDays(-1),DateTimeOffset.Now.AddDays(1)))
                using(var certificate=new X509Certificate2(generated.Export(X509ContentType.Pfx))) {
                    var listener=new TcpListener(IPAddress.Loopback,0);
                    listener.Start();
                    try {
                        var server=Task.Run(delegate {
                            using(var connection=listener.AcceptTcpClient()) {
                                connection.ReceiveTimeout=10000;connection.SendTimeout=10000;
                                using(var stream=new SslStream(connection.GetStream())) {
                                    stream.AuthenticateAsServer(certificate,false,SslProtocols.Tls12,false);
                                    string end="";
                                    while(end!="\r\n\r\n") {
                                        int value=stream.ReadByte();
                                        if(value<0)throw new EndOfStreamException();
                                        end+=(char)value;
                                        if(end.Length>4)end=end.Substring(end.Length-4);
                                    }
                                    var bytes=System.Text.Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                                    stream.Write(bytes,0,bytes.Length);
                                }
                            }
                        });
                        var request=(HttpWebRequest)WebRequest.Create("https://127.0.0.1:"+((IPEndPoint)listener.LocalEndpoint).Port+"/releases.win.json");
                        request.Proxy=null;request.Timeout=10000;request.ReadWriteTimeout=10000;
                        // Trust only this in-memory fixture certificate; leave TLS selection at the runtime default.
                        request.ServerCertificateValidationCallback=delegate {return true;};
                        try {
                            using(var response=(HttpWebResponse)request.GetResponse()) {
                                if(response.StatusCode!=HttpStatusCode.OK)throw new InvalidOperationException("HTTPS feed request failed.");
                            }
                        } catch {
                            if(server.IsFaulted)server.GetAwaiter().GetResult();
                            throw;
                        }
                        server.GetAwaiter().GetResult();
                    } finally {listener.Stop();}
                }
            }
            Console.WriteLine("PASS: Config-free app sources negotiate TLS 1.2 using runtime defaults.");
            return 0;
        } catch(Exception e) {Console.Error.WriteLine(e);return 1;}
    }
}
'@)
    $runtime=@('Velopack.dll','Newtonsoft.Json.dll') | ForEach-Object { Join-Path $root $_ }
    foreach ($dll in $runtime) { Copy-Item -LiteralPath $dll -Destination $work }
    $references=@('PresentationCore.dll','PresentationFramework.dll','WindowsBase.dll') | ForEach-Object {
        '/reference:'+(Join-Path "$framework\WPF" $_)
    }
    $references+=@('System.IO.Compression.dll','System.IO.Compression.FileSystem.dll','System.Net.Http.dll','System.Web.dll') | ForEach-Object {
        '/reference:'+(Join-Path $framework $_)
    }
    $references+=$runtime | ForEach-Object { '/reference:'+$_ }
    $exe=Join-Path $work 'UpdaterChecks.exe'
    & (Join-Path $framework 'csc.exe') /nologo /target:exe /main:UpdaterChecks /platform:x64 /codepage:65001 `
        /reference:System.Xaml.dll /reference:System.Windows.Forms.dll @references "/out:$exe" "/resource:$root\app\Theme.xaml,theme.xaml" $source `
        (Join-Path $root 'app\AssemblyInfo.cs') (Join-Path $root 'app\ReplayTools.cs') (Join-Path $root 'app\AppUpdates.cs')
    if ($LASTEXITCODE -ne 0) { throw 'Updater regression check compilation failed.' }
    & $exe
    if ($LASTEXITCODE -ne 0) { throw 'Updater regression check failed.' }
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
