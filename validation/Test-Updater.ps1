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
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Threading.Tasks;

internal static class UpdaterChecks {
    public static int Main() {
        try {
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
        /reference:System.Xaml.dll /reference:System.Windows.Forms.dll @references "/out:$exe" $source `
        (Join-Path $root 'app\AssemblyInfo.cs') (Join-Path $root 'app\ReplayTools.cs') (Join-Path $root 'app\AppUpdates.cs')
    if ($LASTEXITCODE -ne 0) { throw 'Updater regression check compilation failed.' }
    & $exe
    if ($LASTEXITCODE -ne 0) { throw 'Updater TLS regression check failed.' }
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
