using Osmium.Core.Network;

namespace Osmium.App;

public partial class App
{
    private void QueueRemoteUpdate(RemoteUpdateRequest request)
    {
        // OsmiumX distributes independently via GitHub Releases; do not allow upstream remote auto-overwrite.
        _ = request.RespondAsync(RemoteUpdateStatus.Unavailable);
    }
}
