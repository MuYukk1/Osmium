using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Osmium.App.Services;
using Osmium.Core.Services;

namespace Osmium.App.Views;

public sealed partial class AccountPage
{
    private AgreementManifest? _agreements;
    private Uri? _agreementOrigin;
    private int _agreementGeneration;

    private void ApplyAgreementStrings()
    {
        var intro = LocalizationService.GetString("Acc_AgreementRead");
        var terms = LocalizationService.GetString("Acc_Terms");
        var conjunction = LocalizationService.GetString("Acc_AgreementConjunction");
        var privacy = LocalizationService.GetString("Acc_Privacy");
        AgreementCheck.Content = intro;
        AutomationProperties.SetName(AgreementCheck, $"{intro} {terms}{conjunction}{privacy}");
        AgreementLinks.Inlines.Clear();
        AgreementLinks.Inlines.Add(CreateAgreementLink("terms", terms));
        AgreementLinks.Inlines.Add(new Run { Text = conjunction });
        AgreementLinks.Inlines.Add(CreateAgreementLink("privacy", privacy));
        CrossBorderLink.Content = LocalizationService.GetString("Acc_CrossBorder");
        RecipientsLink.Content = LocalizationService.GetString("Acc_Recipients");
        RetryAgreements.Content = LocalizationService.GetString("Acc_AgreementsRetry");
        AgreementsChangedText.Text = LocalizationService.GetString("Acc_AgreementsChanged");
    }

    private void ResetAgreementConsent()
    {
        _agreementGeneration++;
        AgreementsLoading.IsIndeterminate = false;
        AgreementsLoading.Visibility = Visibility.Collapsed;
        _agreements = null;
        var account = App.Engine.AccountService;
        _agreementOrigin = account.GetServiceBaseUri();
        account.SetAgreementConsent(_agreementOrigin, null);
        AgreementCheck.IsChecked = false;
        AgreementCheck.IsEnabled = false;
    }

    private async Task LoadAgreementsAsync(bool changed = false)
    {
        ResetAgreementConsent();
        int generation = _agreementGeneration;
        AgreementsChangedText.Visibility = changed ? Visibility.Visible : Visibility.Collapsed;
        RetryAgreements.Visibility = Visibility.Collapsed;
        AgreementsLoading.Visibility = Visibility.Visible;
        AgreementsLoading.IsIndeterminate = App.MainWindowInstance?.PresentationPaused != true;
        ApplyAuthAvailabilityUi();
        var account = App.Engine.AccountService;
        var manifest = await account.GetAgreementsAsync();
        if (generation != _agreementGeneration) return;
        AgreementsLoading.IsIndeterminate = false;
        AgreementsLoading.Visibility = Visibility.Collapsed;
        if (account.IsLoggedIn) return;
        if (_agreementOrigin != account.GetServiceBaseUri()) manifest = null;
        _agreements = manifest;
        AgreementCheck.IsEnabled = manifest != null;
        RetryAgreements.Visibility = manifest == null ? Visibility.Visible : Visibility.Collapsed;
    }

    private void AgreementCheck_Changed(object sender, RoutedEventArgs e)
    {
        if (_agreementOrigin == null) return;
        var accepted = AgreementCheck.IsChecked == true && _agreements != null;
        App.Engine.AccountService.SetAgreementConsent(_agreementOrigin, accepted ? _agreements : null);
        if (accepted) AgreementsChangedText.Visibility = Visibility.Collapsed;
        ApplyAuthAvailabilityUi();
    }

    private Hyperlink CreateAgreementLink(string id, string label)
    {
        var link = new Hyperlink();
        link.Inlines.Add(new Run { Text = label });
        link.Click += (_, _) => OpenAgreement(id);
        return link;
    }

    private void AgreementLink_Click(object sender, RoutedEventArgs e)
    {
        if (sender is HyperlinkButton { Tag: string id }) OpenAgreement(id);
    }

    private void OpenAgreement(string id)
    {
        var titleKey = id switch
        {
            "terms" => "Acc_Terms",
            "privacy" => "Acc_Privacy",
            "cross-border" => "Acc_CrossBorder",
            "recipients" => "Acc_Recipients",
            _ => null
        };
        if (titleKey == null) return;
        var account = App.Engine.AccountService;
        var document = _agreements?.Documents.FirstOrDefault(d => d.Id == id);
        var suffix = document != null && _agreementOrigin == account.GetServiceBaseUri()
            ? "?v=" + document.Hash : "";
        AgreementWindow.Show(account.ResolveServiceUri("/api/legal/" + id + suffix), LocalizationService.GetString(titleKey));
    }

    private void RetryAgreements_Click(object sender, RoutedEventArgs e) => _ = LoadAgreementsAsync();

    private void OnAgreementsChanged() => DispatcherQueue.TryEnqueue(() =>
    {
        if (!IsLoaded || App.Engine.AccountService.IsLoggedIn) return;
        if (_inQrLoginFlow) BtnQrBack_Click(this, new RoutedEventArgs());
        _wizardStep = -1;
        UpdateWizardUiState(snapPanels: true);
        _ = LoadAgreementsAsync(true);
    });
}
