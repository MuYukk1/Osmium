using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.App.Views;
using Osmium.Core.Services;

namespace Osmium.App;

public sealed partial class MainWindow
{
    private bool _feedbackBusy;

    private async Task ShowFeedbackAsync(bool suggest)
    {
        if (_feedbackBusy || RootShellGrid.XamlRoot == null) return;
        _feedbackBusy = true;
        NavFeedbackItem.IsEnabled = NavSuggestionItem.IsEnabled = false;
        try
        {
            var account = App.Engine.AccountService;
            long generation = account.LoginGeneration;
            if (suggest)
            {
                await LaunchFeedbackAsync(account, generation, FeedbackTarget.Suggest, []);
                return;
            }
            var body = new StackPanel { Spacing = 12 };
            var choices = new List<(CheckBox Box, FeedbackRecord Item)>();
            var dialog = new ContentDialog
            {
                Title = LocalizationService.GetString("Feedback_Title"),
                RequestedTheme = RootShellGrid.ActualTheme,
                XamlRoot = RootShellGrid.XamlRoot,
                Content = new ScrollViewer
                {
                    MaxHeight = Math.Min(480, RootShellGrid.ActualHeight * .55),
                    Content = body,
                    HorizontalScrollMode = ScrollMode.Disabled,
                    HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
                },
                PrimaryButtonText = LocalizationService.GetString("Feedback_New"),
                SecondaryButtonText = LocalizationService.GetString("Feedback_Mine"),
                CloseButtonText = LocalizationService.GetString("Dialog_Cancel")
            };
            bool useLatest = false;
            FeedbackRecord? latest = null;
            if (account.CanUseFeedbackAccount)
            {
                IReadOnlyList<FeedbackRecord> records;
                try
                {
                    records = await account.ReadFeedbackLogsAsync();
                }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException)
                {
                    records = [];
                    body.Children.Add(FeedbackText("Feedback_ReadFailed"));
                }
                if (generation != account.LoginGeneration || !account.CanUseFeedbackAccount) return;
                if (records.Count > 0)
                {
                    body.Children.Add(FeedbackText("Feedback_Hint"));
                    latest = records.FirstOrDefault(item => !item.IsLegacy);
                    if (latest != null)
                    {
                        var quick = new Button { Content = LocalizationService.GetString("Feedback_Latest") };
                        quick.Click += (_, _) =>
                        {
                            useLatest = true;
                            dialog.Hide();
                        };
                        body.Children.Add(quick);
                    }
                    body.Children.Add(FeedbackText("Feedback_Local"));
                    var list = new StackPanel { Spacing = 2 };
                    body.Children.Add(list);
                    foreach (var record in records)
                    {
                        var role = LocalizationService.GetString(record.IsHost ? "Feedback_Host" : "Feedback_Controller");
                        var label = LocalizationService.Format("Feedback_RecordFmt", record.Start.ToString("G"), role,
                            TimeSpan.FromSeconds(record.Seconds).ToString("c"));
                        if (record.IsLegacy) label += Environment.NewLine + LocalizationService.GetString("Feedback_Legacy");
                        var box = new CheckBox { Content = new TextBlock { Text = label, TextWrapping = TextWrapping.Wrap } };
                        choices.Add((box, record));
                        list.Children.Add(box);
                        box.Checked += UpdateSelection;
                        box.Unchecked += UpdateSelection;
                    }
                }
                else if (body.Children.Count == 0) body.Children.Add(FeedbackText("Feedback_Empty"));
            }
            else body.Children.Add(FeedbackText("Feedback_Manual"));

            void UpdateSelection(object sender, RoutedEventArgs args)
            {
                int count = choices.Count(item => item.Box.IsChecked == true);
                foreach (var choice in choices) choice.Box.IsEnabled = count < 6 || choice.Box.IsChecked == true;
                dialog.PrimaryButtonText = LocalizationService.GetString(count == 0 ? "Feedback_New" : "Feedback_Upload");
                dialog.SecondaryButtonText = LocalizationService.GetString(count == 0 ? "Feedback_Mine" : "Feedback_Update");
            }

            var result = await dialog.ShowAsync();
            if ((!useLatest && result == ContentDialogResult.None) || generation != account.LoginGeneration) return;
            var target = result == ContentDialogResult.Secondary ? FeedbackTarget.Mine : FeedbackTarget.Report;
            FeedbackRecord[] selected = useLatest && latest != null ? [latest] :
                choices.Where(item => item.Box.IsChecked == true).Select(item => item.Item).ToArray();
            await LaunchFeedbackAsync(account, generation, target, selected);
        }
        catch (Exception error)
        {
            App.Engine.Logging.Warn($"Feedback dialog failed: {error.GetType().Name}");
        }
        finally
        {
            _feedbackBusy = false;
            NavFeedbackItem.IsEnabled = NavSuggestionItem.IsEnabled = true;
        }
    }

    private static TextBlock FeedbackText(string key) =>
        new() { Text = LocalizationService.GetString(key), TextWrapping = TextWrapping.Wrap };

    private async Task LaunchFeedbackAsync(AccountService account, long generation, FeedbackTarget target,
        FeedbackRecord[] records)
    {
        string failureKey = "Feedback_OpenFailed";
        try
        {
            var upload = await account.CreateFeedbackUploadAsync(target, records, generation);
            if (upload != null)
            {
                FeedbackPortalWindow.Show(account, generation, upload);
                return;
            }
        }
        catch (FeedbackSizeException)
        {
            failureKey = "Feedback_SizeExceeded";
        }
        catch (Exception error)
        {
            App.Engine.Logging.Warn($"Feedback portal failed: {error.GetType().Name}");
        }
        if (generation != account.LoginGeneration || RootShellGrid.XamlRoot == null) return;
        var failure = new ContentDialog
        {
            Title = LocalizationService.GetString(target == FeedbackTarget.Suggest ? "Feedback_Suggest" : "Feedback_Title"),
            XamlRoot = RootShellGrid.XamlRoot,
            RequestedTheme = RootShellGrid.ActualTheme,
            Content = FeedbackText(failureKey),
            PrimaryButtonText = LocalizationService.GetString("Feedback_Web"),
            CloseButtonText = LocalizationService.GetString("Dialog_Close")
        };
        if (await failure.ShowAsync() == ContentDialogResult.Primary && generation == account.LoginGeneration)
            FeedbackPortalWindow.Show(account, generation, new FeedbackUpload(target));
    }
}
