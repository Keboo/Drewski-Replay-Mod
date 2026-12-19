using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Threading;
using Velopack;
using Velopack.Sources;

namespace Drewski.Replay {
internal sealed class AppUpdates : IDisposable {
    // Use the fork while testing; restore the upstream URL before submitting the PR.
    internal const string RepositoryUrl = "https://github.com/Keboo/Drewski-Replay-Mod";
    readonly UpdateManager manager;
    readonly Func<bool> jobRunning;
    readonly Action changed;
    readonly Action<string> log;
    readonly Action<VelopackAsset> apply;
    readonly DispatcherTimer timer = new DispatcherTimer();
    readonly CancellationTokenSource cancellation = new CancellationTokenSource();
    UpdateInfo available;
    VelopackAsset pending;
    bool busy, closed, started;
    public string Status { get; private set; }
    public bool HasError { get; private set; }
    public string ButtonText {
        get { return pending != null ? "Restart & apply" : available != null ? "Download update" : "Check for updates"; }
    }
    public bool CanAct {
        get { return !closed && manager.IsInstalled && !busy && (pending == null || !jobRunning()); }
    }
    public bool IsInstalled { get { return manager.IsInstalled; } }
    public Uri ReleaseNotesUrl {
        get { return available!=null || pending!=null ? new Uri(RepositoryUrl+"/releases/latest") : null; }
    }

    public AppUpdates(UpdateManager manager,Func<bool> jobRunning,Action changed,Action<string> log,Action<VelopackAsset> apply=null) {
        this.manager=manager; this.jobRunning=jobRunning; this.changed=changed; this.log=log;
        this.apply=apply ?? delegate(VelopackAsset asset) { manager.ApplyUpdatesAndRestart(asset); };
        Status="Install the app to enable updates.";
        timer.Interval=TimeSpan.FromHours(1);
        timer.Tick+=async delegate { await CheckAsync(); };
    }
    public static UpdateManager CreateManager() {
        return new UpdateManager(new GithubSource(RepositoryUrl,null,false));
    }
    public async Task StartAsync() {
        if(started || closed)return;
        started=true;
        try {
            if(!manager.IsInstalled){Refresh();return;}
            pending=manager.UpdatePendingRestart;
            timer.Start();
            await CheckAsync();
        } catch(Exception e) { Fail("Could not initialize updates",e); }
    }
    public async Task CheckAsync() {
        if(closed || busy || !manager.IsInstalled)return;
        busy=true;
        if(pending==null){Status="Checking for updates...";HasError=false;}
        Refresh();
        try {
            var update=await manager.CheckForUpdatesAsync();
            if(closed)return;
            if(update!=null)available=update;
            HasError=false;
            Status=pending!=null ? ReadyMessage() : available!=null
                ? "Version "+available.TargetFullRelease.Version+" is available."
                : "Up to date ("+manager.CurrentVersion+").";
        } catch(Exception e) { Fail("Update check failed",e); }
        finally {busy=false;Refresh();}
    }
    public async Task ActAsync() {
        if(closed || busy || !manager.IsInstalled)return;
        if(pending!=null) {
            if(jobRunning()){Status="Finish the active job before restarting.";Refresh();return;}
            busy=true;HasError=false;Status="Restarting to apply the update...";Refresh();
            try {apply(pending);}
            catch(Exception e){busy=false;Fail("Could not apply update",e);}
            return;
        }
        if(available==null){await CheckAsync();return;}
        busy=true;HasError=false;Status="Downloading update...";Refresh();
        bool downloading=true;
        IProgress<int> progress=new Progress<int>(delegate(int value) {
            if(closed || !downloading)return;
            Status="Downloading update... "+value+"%";Refresh();
        });
        try {
            await manager.DownloadUpdatesAsync(available,progress.Report,cancellation.Token);
            if(closed)return;
            pending=available.TargetFullRelease;
            Status=ReadyMessage();
        } catch(OperationCanceledException e) {
            if(!closed)Fail("Update download cancelled",e);
        } catch(Exception e) { Fail("Update download failed",e); }
        finally {downloading=false;busy=false;Refresh();}
    }
    string ReadyMessage(){return "Version "+pending.Version+" is ready. Restart to apply.";}
    void Fail(string message,Exception e) {
        if(closed)return;
        HasError=true;
        Status=message+". "+(pending!=null ? "The downloaded update is still ready. " : "")+"Try again.";
        log(message+": "+e.GetBaseException().Message);
        Refresh();
    }
    public void Refresh(){if(!closed)changed();}
    public void Dispose() {
        if(closed)return;
        closed=true;timer.Stop();cancellation.Cancel();cancellation.Dispose();
    }
}
}
