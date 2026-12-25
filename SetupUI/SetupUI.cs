using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace AdoServerLabAutoOrchestrator
{
    public static class Program
    {
        [STAThread]
        public static void Main()
        {
            var app = new Application();
            app.DispatcherUnhandledException += delegate(object sender, DispatcherUnhandledExceptionEventArgs e)
            {
                MessageBox.Show(e.Exception.Message, "Setup UI error", MessageBoxButton.OK, MessageBoxImage.Error);
                e.Handled = true;
            };
            app.Run(new SetupWindow());
        }
    }

    public sealed class Choice
    {
        public string Value { get; private set; }
        public string Label { get; private set; }
        public Choice(string value, string label) { Value = value; Label = label; }
        public override string ToString() { return Label; }
    }

    public sealed class SetupWindow : Window
    {
        private const string AutoRefreshMessage = "Refreshes every 10 seconds. Closing this window does not stop setup.";
        private static readonly Brush NoticeInfo = new SolidColorBrush(Color.FromRgb(7, 89, 133));
        private static readonly Brush NoticeWarning = new SolidColorBrush(Color.FromRgb(138, 75, 8));
        private static readonly Brush NoticeDanger = new SolidColorBrush(Color.FromRgb(185, 28, 28));
        private static readonly Brush NoticeSuccess = new SolidColorBrush(Color.FromRgb(21, 128, 61));
        private static readonly Brush AzureAccent = new SolidColorBrush(Color.FromRgb(0, 103, 184));
        private readonly string folder = AppDomain.CurrentDomain.BaseDirectory;
        private readonly string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
            @"System32\WindowsPowerShell\v1.0\powershell.exe");
        private readonly ComboBox version = new ComboBox();
        private readonly ComboBox components = new ComboBox();
        private readonly ComboBox patch = new ComboBox();
        private readonly ComboBox email = new ComboBox();
        private readonly ComboBox joinMode = new ComboBox { IsEnabled = false,
            ToolTip = "Detected from this VM, or preserved from the saved setup. The UI does not change domain membership." };
        private readonly TextBox domain = new TextBox { IsReadOnly = true };
        private readonly TextBox dnsHostName = new TextBox();
        private readonly TextBox instance = new TextBox { Text = "localhost" };
        private readonly CheckBox license = new CheckBox { Content = "I _accept the Microsoft Developer/evaluation license terms." };
        private readonly RadioButton strictOs = new RadioButton { Content = new TextBlock { Text = "Require supported OS (recommended)",
            TextWrapping = TextWrapping.Wrap }, GroupName = "OsValidation", IsChecked = true };
        private readonly RadioButton unsupportedOs = new RadioButton { Content = new TextBlock { Text = "Try unsupported OS (lab only; may fail)",
            TextWrapping = TextWrapping.Wrap }, GroupName = "OsValidation" };
        private readonly TextBlock machine = new TextBlock { TextWrapping = TextWrapping.Wrap };
        private readonly TextBlock notes = new TextBlock { TextWrapping = TextWrapping.Wrap, LineHeight = 19,
            Foreground = new SolidColorBrush(Color.FromRgb(51, 65, 85)) };
        private readonly TextBlock status = new TextBlock { Text = "Loading VM information...", TextWrapping = TextWrapping.Wrap };
        private readonly TextBlock errors = new TextBlock { Foreground = Brushes.Firebrick, TextWrapping = TextWrapping.Wrap };
        private readonly TextBlock safetySummary = new TextBlock { Text = "LAB ONLY | Automatic reboots | No backups",
            Foreground = NoticeWarning, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap };
        private readonly TextBlock blockers = new TextBlock { Foreground = NoticeDanger, TextWrapping = TextWrapping.Wrap };
        private readonly Expander importantNotices = new Expander { Header = "Important notices", IsExpanded = false };
        private readonly TabControl detailTabs = new TabControl();
        private readonly ItemsControl readinessChecks = new ItemsControl();
        private readonly ItemsControl healthChecks = new ItemsControl();
        private int noticeCount;
        private readonly TextBox logs = new TextBox { IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            FontFamily = new FontFamily("Consolas"), FontSize = 12 };
        private readonly ProgressBar progress = new ProgressBar { Minimum = 0, Maximum = 100, Height = 15 };
        private readonly Button start = new Button { Content = "Start _installation" };
        private readonly Button resume = new Button { Content = "Re_sume saved setup" };
        private readonly Button refresh = new Button { Content = "_Refresh" };
        private readonly Button export = new Button { Content = "_Export diagnostics" };
        private readonly Button readiness = new Button { Content = "Chec_k readiness" };
        private readonly Button health = new Button { Content = "Check hea_lth" };
        private readonly Button openDevOps = new Button { Content = "Open Azure DevOps" };
        private readonly Button openMail = new Button { Content = "Open mail capture" };
        private readonly TextBlock readinessReport = new TextBlock { TextWrapping = TextWrapping.Wrap,
            LineHeight = 22,
            Text = "Readiness has not been checked. Installation always rechecks prerequisites." };
        private readonly TextBlock dashboard = new TextBlock { TextWrapping = TextWrapping.Wrap, LineHeight = 22 };
        private readonly TextBlock refreshNote = new TextBlock { Text = AutoRefreshMessage,
            TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6, 0, 6) };
        private readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(10) };
        private readonly ScrollViewer optionsScroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        private readonly DockPanel blockerRow = new DockPanel { Visibility = Visibility.Collapsed };
        private bool readinessRan;
        private int readinessFailures;
        private readonly UniformGrid stepList = new UniformGrid { Columns = 2, Margin = new Thickness(0, 8, 0, 0) };
        private readonly ProgressBar readinessBusy = new ProgressBar { IsIndeterminate = true, Height = 4,
            Margin = new Thickness(0, 0, 0, 8), Visibility = Visibility.Collapsed };
        private readonly ProgressBar healthBusy = new ProgressBar { IsIndeterminate = true, Height = 4,
            Margin = new Thickness(0, 0, 0, 8), Visibility = Visibility.Collapsed };
        private readonly TextBlock startHint = new TextBlock { TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Right,
            Margin = new Thickness(16, 0, 0, 0) };
        private const string EmptyResults = "Nothing to show yet. Links and health checks appear here after setup completes.";
        // Light theme control templates; high-contrast mode keeps the Windows defaults.
        private const string Styles = @"
<ResourceDictionary xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml'>
  <Style TargetType='Button'>
    <Setter Property='Background' Value='White'/><Setter Property='Foreground' Value='#075985'/>
    <Setter Property='BorderBrush' Value='#93C5FD'/><Setter Property='BorderThickness' Value='1'/>
    <Setter Property='Padding' Value='14,5'/><Setter Property='MinHeight' Value='32'/>
    <Setter Property='Template'><Setter.Value><ControlTemplate TargetType='Button'>
      <Border x:Name='frame' CornerRadius='4' Background='{TemplateBinding Background}' BorderBrush='{TemplateBinding BorderBrush}' BorderThickness='{TemplateBinding BorderThickness}'>
        <ContentPresenter x:Name='content' Margin='{TemplateBinding Padding}' HorizontalAlignment='Center' VerticalAlignment='Center' RecognizesAccessKey='True'/>
      </Border>
      <ControlTemplate.Triggers>
        <Trigger Property='IsMouseOver' Value='True'><Setter TargetName='frame' Property='Opacity' Value='0.85'/></Trigger>
        <Trigger Property='IsPressed' Value='True'><Setter TargetName='frame' Property='Opacity' Value='0.7'/></Trigger>
        <Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='frame' Property='BorderBrush' Value='#0F172A'/></Trigger>
        <Trigger Property='IsEnabled' Value='False'>
          <Setter TargetName='frame' Property='Background' Value='#E2E8F0'/><Setter TargetName='frame' Property='BorderBrush' Value='#CBD5E1'/>
          <Setter TargetName='content' Property='TextElement.Foreground' Value='#475569'/>
        </Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType='TextBox'>
    <Setter Property='Background' Value='White'/><Setter Property='BorderBrush' Value='#CBD5E1'/><Setter Property='Padding' Value='6,3'/>
    <Setter Property='VerticalContentAlignment' Value='Center'/>
    <Setter Property='Template'><Setter.Value><ControlTemplate TargetType='TextBox'>
      <Border x:Name='frame' CornerRadius='4' BorderThickness='1' Background='{TemplateBinding Background}' BorderBrush='{TemplateBinding BorderBrush}'>
        <ScrollViewer x:Name='PART_ContentHost' Margin='{TemplateBinding Padding}' VerticalAlignment='{TemplateBinding VerticalContentAlignment}'/>
      </Border>
      <ControlTemplate.Triggers>
        <Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='frame' Property='BorderBrush' Value='#0067B8'/></Trigger>
        <Trigger Property='IsReadOnly' Value='True'><Setter TargetName='frame' Property='Background' Value='#F1F5F9'/></Trigger>
        <Trigger Property='IsEnabled' Value='False'><Setter TargetName='frame' Property='Background' Value='#F1F5F9'/><Setter Property='Foreground' Value='#475569'/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType='ComboBox'>
    <Setter Property='Background' Value='White'/><Setter Property='BorderBrush' Value='#CBD5E1'/><Setter Property='Foreground' Value='#1E293B'/>
    <Setter Property='Padding' Value='8,4,26,4'/>
    <Setter Property='Template'><Setter.Value><ControlTemplate TargetType='ComboBox'>
      <Grid>
        <ToggleButton x:Name='toggle' Focusable='False' ClickMode='Press' Background='{TemplateBinding Background}' BorderBrush='{TemplateBinding BorderBrush}'
            IsChecked='{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}'>
          <ToggleButton.Template><ControlTemplate TargetType='ToggleButton'>
            <Border CornerRadius='4' BorderThickness='1' Background='{TemplateBinding Background}' BorderBrush='{TemplateBinding BorderBrush}'>
              <Path Data='M0,0 L4,4 L8,0' Stroke='#475569' StrokeThickness='1.4' HorizontalAlignment='Right' VerticalAlignment='Center' Margin='0,0,10,0'/>
            </Border>
          </ControlTemplate></ToggleButton.Template>
        </ToggleButton>
        <ContentPresenter x:Name='content' IsHitTestVisible='False' Margin='{TemplateBinding Padding}' VerticalAlignment='Center'
            Content='{TemplateBinding SelectionBoxItem}' ContentTemplate='{TemplateBinding SelectionBoxItemTemplate}'/>
        <Popup x:Name='PART_Popup' Placement='Bottom' AllowsTransparency='True' Focusable='False' IsOpen='{TemplateBinding IsDropDownOpen}'>
          <Border Background='White' BorderBrush='#94A3B8' BorderThickness='1' CornerRadius='4' MaxHeight='{TemplateBinding MaxDropDownHeight}'
              MinWidth='{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}'>
            <ScrollViewer><ItemsPresenter KeyboardNavigation.DirectionalNavigation='Contained'/></ScrollViewer>
          </Border>
        </Popup>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property='IsKeyboardFocusWithin' Value='True'><Setter TargetName='toggle' Property='BorderBrush' Value='#0067B8'/></Trigger>
        <Trigger Property='IsEnabled' Value='False'>
          <Setter TargetName='toggle' Property='Background' Value='#F1F5F9'/><Setter TargetName='content' Property='TextElement.Foreground' Value='#475569'/>
        </Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType='TabControl'>
    <Setter Property='Background' Value='Transparent'/><Setter Property='BorderThickness' Value='0'/><Setter Property='Padding' Value='0,6,0,0'/>
  </Style>
  <Style TargetType='TabItem'>
    <Setter Property='Template'><Setter.Value><ControlTemplate TargetType='TabItem'>
      <Border x:Name='frame' Padding='14,5' Background='Transparent' BorderThickness='0,0,0,2' BorderBrush='Transparent'>
        <ContentPresenter x:Name='content' ContentSource='Header' RecognizesAccessKey='True'/>
      </Border>
      <ControlTemplate.Triggers>
        <Trigger Property='IsSelected' Value='True'>
          <Setter TargetName='frame' Property='BorderBrush' Value='#0067B8'/><Setter TargetName='content' Property='TextElement.Foreground' Value='#0067B8'/>
        </Trigger>
        <Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='frame' Property='Background' Value='#E0F2FE'/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
</ResourceDictionary>";
        private readonly Dictionary<string, Dictionary<string, object>> releases = new Dictionary<string, Dictionary<string, object>>();
        private bool metadataReady, serverAllowed, joinedDomain, snapshotReady, hasState, canResume, refreshing, exporting, clientOs, legacySsms, windowClosed;
        private string detectedDomain = "", computerName = "";
        private bool checking, updatingOptions, completed;
        private string devOpsUrl = "", mailUrl = "";
        private Process console;

        public SetupWindow()
        {
            Title = "AdoServerLabAutoOrchestrator";
            Background = SystemParameters.HighContrast ? SystemColors.WindowBrush : new SolidColorBrush(Color.FromRgb(243, 247, 252));
            Foreground = SystemParameters.HighContrast ? SystemColors.WindowTextBrush : new SolidColorBrush(Color.FromRgb(30, 41, 59));
            FontFamily = new FontFamily("Segoe UI"); FontSize = 14;
            if (!SystemParameters.HighContrast) {
                Resources.MergedDictionaries.Add((ResourceDictionary)XamlReader.Parse(Styles));
                start.Background = AzureAccent; start.BorderBrush = AzureAccent; start.Foreground = Brushes.White;
            }
            logs.VerticalContentAlignment = VerticalAlignment.Stretch;
            progress.Foreground = SystemParameters.HighContrast ? SystemColors.HighlightBrush : NoticeSuccess;
            notes.Foreground = SystemParameters.HighContrast ? SystemColors.WindowTextBrush : notes.Foreground;
            errors.Foreground = AccessibleBrush(NoticeDanger); blockers.Foreground = AccessibleBrush(NoticeDanger);
            safetySummary.Foreground = AccessibleBrush(NoticeWarning);
            using (var stream = typeof(SetupWindow).Assembly.GetManifestResourceStream("AdoServerLabAutoOrchestrator.AppIcon.ico"))
            {
                if (stream == null) throw new InvalidDataException("Embedded application icon is missing.");
                var decoder = new IconBitmapDecoder(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
                Icon = decoder.Frames[decoder.Frames.Count - 1];
            }
            FitWorkArea(SystemParameters.WorkArea);
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            var root = new Grid { Margin = new Thickness(16) };
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            root.RowDefinitions.Add(new RowDefinition());
            root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var heading = new Grid { Margin = new Thickness(0, 0, 0, 10) };
            heading.ColumnDefinitions.Add(new ColumnDefinition());
            heading.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var titles = new StackPanel();
            titles.Children.Add(new TextBlock { Text = "Azure DevOps Server Lab Setup", FontSize = 22, FontWeight = FontWeights.SemiBold,
                Foreground = AccessibleBrush(AzureAccent) });
            titles.Children.Add(machine);
            heading.Children.Add(titles);
            root.Children.Add(heading);
            var body = new Grid();
            body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1.1, GridUnitType.Star), MaxWidth = 480 });
            body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(14) });
            body.ColumnDefinitions.Add(new ColumnDefinition());
            Grid.SetRow(body, 1); root.Children.Add(body);
            var panel = new StackPanel { Margin = new Thickness(0, 0, 4, 0) };
            optionsScroll.Content = panel;
            body.Children.Add(Card(optionsScroll));
            var form = new Grid();
            form.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(148) });
            form.ColumnDefinitions.Add(new ColumnDefinition());
            AddField(form, 0, "DevOps / SQL _version", version);
            AddField(form, 1, "_Components", components);
            AddField(form, 2, "DevOps _patch", patch);
            AddField(form, 3, "E_mail", email);
            AddField(form, 4, "Detected membership", joinMode);
            AddField(form, 5, "Existing AD domain", domain);
            AddField(form, 6, "_DNS hostname", dnsHostName);
            AddField(form, 7, "Local SQL i_nstance", instance);
            panel.Children.Add(form);
            var osChoices = new StackPanel { Margin = new Thickness(0, 6, 0, 4) };
            strictOs.Margin = new Thickness(0, 0, 0, 4);
            osChoices.Children.Add(strictOs); osChoices.Children.Add(unsupportedOs);
            form.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var osLabel = new TextBlock { Text = "OS check", Margin = new Thickness(0, 6, 8, 0) };
            Grid.SetRow(osLabel, 8); Grid.SetRow(osChoices, 8); Grid.SetColumn(osChoices, 1);
            form.Children.Add(osLabel); form.Children.Add(osChoices);
            joinMode.Items.Add(new Choice("Domain", "Domain (already joined)"));
            joinMode.Items.Add(new Choice("Workgroup", "Workgroup (local account)"));
            components.Items.Add(new Choice("Both", "SQL + Azure DevOps"));
            components.Items.Add(new Choice("SqlOnly", "SQL only (includes SSMS)"));
            components.Items.Add(new Choice("DevOpsOnly", "Azure DevOps only (existing local SQL)"));
            components.SelectedIndex = 0;
            email.Items.Add(new Choice("Capture", "Local SMTP capture"));
            email.Items.Add(new Choice("None", "No SMTP setup"));
            email.SelectedIndex = 0;
            importantNotices.Content = notes;
            panel.Children.Add(new Border { Child = importantNotices, Padding = new Thickness(10, 8, 10, 8), CornerRadius = new CornerRadius(6),
                Margin = new Thickness(0, 6, 0, 0), BorderThickness = new Thickness(1),
                BorderBrush = AccessibleBrush(new SolidColorBrush(Color.FromRgb(203, 213, 225))),
                Background = SystemParameters.HighContrast ? SystemColors.WindowBrush : new SolidColorBrush(Color.FromRgb(248, 250, 252)) });
            var actions = new StackPanel { Margin = new Thickness(0, 10, 0, 0) };
            var summaryRow = new Grid();
            summaryRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            summaryRow.ColumnDefinitions.Add(new ColumnDefinition());
            Grid.SetColumn(startHint, 1);
            summaryRow.Children.Add(safetySummary); summaryRow.Children.Add(startHint);
            actions.Children.Add(summaryRow);
            var showDetails = new Button { Content = "Sho_w details", VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(10, 2, 0, 0) };
            showDetails.Click += delegate { importantNotices.IsExpanded = true; importantNotices.BringIntoView(); };
            DockPanel.SetDock(showDetails, Dock.Right);
            blockers.VerticalAlignment = VerticalAlignment.Center;
            blockerRow.Children.Add(showDetails); blockerRow.Children.Add(blockers);
            actions.Children.Add(blockerRow);
            actions.Children.Add(new ScrollViewer { Content = errors, MaxHeight = 60,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });
            var commands = new Grid { Margin = new Thickness(0, 8, 0, 0) };
            commands.ColumnDefinitions.Add(new ColumnDefinition());
            commands.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            license.Content = new AccessText { Text = "I _accept the Microsoft Developer/evaluation license terms.", TextWrapping = TextWrapping.Wrap };
            license.VerticalAlignment = license.VerticalContentAlignment = VerticalAlignment.Center;
            commands.Children.Add(license);
            var buttons = new StackPanel { Orientation = Orientation.Horizontal };
            foreach (var button in new[] { readiness, start, resume })
            {
                button.Margin = new Thickness(8, 0, 0, 0);
                buttons.Children.Add(button);
            }
            Grid.SetColumn(buttons, 1); commands.Children.Add(buttons);
            actions.Children.Add(commands);
            var docs = new Button { Content = "_Help / licenses" };
            docs.Click += delegate { OpenPath(Path.Combine(folder, @"GuestSetup\README.md")); };
            var secondaryActions = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Top };
            foreach (var button in new[] { export, docs }) {
                button.Margin = new Thickness(8, 0, 0, 0);
                secondaryActions.Children.Add(button);
            }
            Grid.SetColumn(secondaryActions, 1); heading.Children.Add(secondaryActions);
            Grid.SetRow(actions, 2); root.Children.Add(actions);
            var progressPanel = new Grid();
            for (int index = 0; index < 4; index++) progressPanel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            progressPanel.RowDefinitions.Add(new RowDefinition());
            var statusRow = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
            refresh.VerticalAlignment = VerticalAlignment.Top; refresh.Margin = new Thickness(8, 0, 0, 0);
            DockPanel.SetDock(refresh, Dock.Right); statusRow.Children.Add(refresh);
            statusRow.Children.Add(new ScrollViewer { Content = status, MaxHeight = 96,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });
            progressPanel.Children.Add(statusRow);
            Grid.SetRow(progress, 1); progressPanel.Children.Add(progress);
            Grid.SetRow(stepList, 2); progressPanel.Children.Add(stepList);
            Grid.SetRow(refreshNote, 3); progressPanel.Children.Add(refreshNote);
            Grid.SetRow(logs, 4); progressPanel.Children.Add(logs);
            var readinessPanel = new StackPanel();
            readinessPanel.Children.Add(readinessBusy);
            readinessPanel.Children.Add(readinessReport); readinessPanel.Children.Add(readinessChecks);
            detailTabs.Items.Add(new TabItem { Header = "Readiness", Content = ReportCard(readinessPanel) });
            detailTabs.Items.Add(new TabItem { Header = "Progress", Content = Card(progressPanel) });
            var results = new DockPanel();
            var resultButtons = new WrapPanel();
            foreach (var button in new[] { health, openDevOps, openMail }) {
                button.Margin = new Thickness(0, 8, 8, 0); button.Padding = new Thickness(10, 5, 10, 5);
                resultButtons.Children.Add(button);
            }
            DockPanel.SetDock(resultButtons, Dock.Bottom); results.Children.Add(resultButtons);
            var healthPanel = new StackPanel();
            healthPanel.Children.Add(healthBusy); healthPanel.Children.Add(dashboard); healthPanel.Children.Add(healthChecks);
            results.Children.Add(ReportCard(healthPanel));
            detailTabs.Items.Add(new TabItem { Header = "Results", Content = results });
            detailTabs.SelectedIndex = 0;
            Grid.SetColumn(detailTabs, 2); body.Children.Add(detailTabs); Content = root;
            SetReport(readinessReport, "Not checked yet. Select Check readiness to see whether this PC is ready. Nothing is installed or changed.");
            SetReport(dashboard, EmptyResults);
            foreach (var button in new[] { start, resume, refresh, export, readiness, health, openDevOps, openMail, docs, showDetails })
                AutomationProperties.SetName(button, Convert.ToString(button.Content).Replace("_", ""));
            AutomationProperties.SetName(strictOs, "Require supported OS (recommended)");
            AutomationProperties.SetName(unsupportedOs, "Try unsupported OS (lab only; may fail)");
            AutomationProperties.SetName(license, "Accept Microsoft Developer/evaluation license terms");
            AutomationProperties.SetName(logs, "Setup log output");
            AutomationProperties.SetName(progress, "Setup stage progress");
            AutomationProperties.SetName(readinessBusy, "Checking readiness");
            AutomationProperties.SetName(healthBusy, "Checking health");
            startHint.Foreground = SystemParameters.HighContrast ? SystemColors.WindowTextBrush :
                new SolidColorBrush(Color.FromRgb(71, 85, 105));
            progress.ToolTip = AutoRefreshMessage;
            AutomationProperties.SetName(readinessChecks, "Readiness check results");
            AutomationProperties.SetName(healthChecks, "Current health check results");
            version.SelectionChanged += delegate { UpdateOptions(); };
            components.SelectionChanged += delegate { UpdateOptions(); };
            patch.SelectionChanged += delegate { UpdateNotes(); };
            license.Checked += delegate { UpdateButtons(); };
            license.Unchecked += delegate { UpdateButtons(); };
            strictOs.Checked += delegate { UpdateNotes(); UpdateButtons(); };
            unsupportedOs.Checked += delegate { UpdateNotes(); UpdateButtons(); };
            start.Click += delegate { Launch(false); };
            resume.Click += delegate { Launch(true); };
            refresh.Click += async delegate { await RefreshSnapshot(); };
            export.Click += async delegate { await ExportDiagnostics(); };
            readiness.Click += async delegate { await RunChecks(false); };
            health.Click += async delegate { await RunChecks(true); };
            openDevOps.Click += delegate { OpenPath(devOpsUrl); };
            openMail.Click += delegate { OpenPath(mailUrl); };
            foreach (var box in new[] { version, components, patch, email })
                box.SelectionChanged += delegate { InvalidateReadiness(); };
            dnsHostName.TextChanged += delegate { InvalidateReadiness(); };
            instance.TextChanged += delegate { InvalidateReadiness(); };
            strictOs.Checked += delegate { InvalidateReadiness(); };
            unsupportedOs.Checked += delegate { InvalidateReadiness(); };
            timer.Tick += async delegate { await RefreshSnapshot(); };
            Loaded += async delegate
            {
                await LoadMetadata();
                if (!windowClosed) { timer.Start(); await RefreshSnapshot(); }
            };
            Closed += delegate { windowClosed = true; timer.Stop(); if (console != null) console.Dispose(); };
            UpdateButtons();
        }

        private static void AddField(Grid grid, int row, string title, Control control)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var label = new Label { Content = title, Target = control, Padding = new Thickness(0, 0, 8, 0),
                VerticalAlignment = VerticalAlignment.Center };
            control.Margin = new Thickness(0, 3, 0, 3);
            control.MinHeight = 32;
            var box = control as ComboBox;
            if (box != null) box.SelectionChanged += delegate { box.ToolTip = box.SelectedItem == null ? null : box.SelectedItem.ToString(); };
            AutomationProperties.SetName(control, title.Replace("_", ""));
            AutomationProperties.SetLabeledBy(control, label);
            Grid.SetRow(label, row); Grid.SetRow(control, row); Grid.SetColumn(control, 1);
            grid.Children.Add(label); grid.Children.Add(control);
        }

        private void FitWorkArea(Rect area)
        {
            double availableWidth = Math.Max(1, area.Width - 24);
            double availableHeight = Math.Max(1, area.Height - 24);
            MinWidth = Math.Min(880, availableWidth); MinHeight = Math.Min(600, availableHeight);
            Width = Math.Min(960, availableWidth); Height = Math.Min(720, availableHeight);
        }

        private static Border Card(UIElement content)
        {
            return new Border {
                Background = SystemParameters.HighContrast ? SystemColors.WindowBrush : Brushes.White,
                BorderBrush = SystemParameters.HighContrast ? SystemColors.WindowTextBrush : new SolidColorBrush(Color.FromRgb(203, 213, 225)),
                BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(6),
                Padding = new Thickness(12), Child = content
            };
        }

        private static Border ReportCard(UIElement content)
        {
            return Card(new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });
        }

        private static Brush AccessibleBrush(Brush brush)
        {
            return SystemParameters.HighContrast ? SystemColors.WindowTextBrush : brush;
        }

        private static void SetCheckResults(TextBlock summary, ItemsControl list, Dictionary<string, object> data)
        {
            object raw;
            if (!data.TryGetValue("Checks", out raw) || !(raw is object[]))
                throw new InvalidDataException("Missing or invalid structured bridge checks.");
            var rows = new List<Dictionary<string, object>>();
            int failures = 0;
            foreach (object item in (object[])raw) {
                var row = item as Dictionary<string, object>;
                if (row == null) throw new InvalidDataException("Invalid check row.");
                string name = Text(row, "Name"), state = Text(row, "Status");
                Text(row, "Detail");
                if (String.IsNullOrWhiteSpace(name) || (state != "PASS" && state != "FAIL" && state != "WARN" &&
                    state != "INFO" && state != "NOT TESTED")) throw new InvalidDataException("Invalid check name or status.");
                if (state == "FAIL") failures++;
                rows.Add(row);
            }
            object count;
            if (rows.Count == 0 || !data.TryGetValue("Failed", out count) || !(count is int) || (int)count != failures)
                throw new InvalidDataException("Structured checks do not match the failure count.");
            string notice = Text(data, "Summary");
            list.Items.Clear();
            int passed = 0, review = 0;
            foreach (var row in rows) {
                string state = Text(row, "Status");
                if (state == "PASS") passed++;
                else if (state == "WARN" || state == "NOT TESTED") review++;
            }
            string headline = failures == 0 && review == 0 ? "All " + passed + " checks passed" :
                (failures == 0 ? "" : failures + (failures == 1 ? " problem, " : " problems, ")) + passed + " passed" +
                (review == 0 ? "" : ", " + review + " not verified");
            summary.Inlines.Clear();
            summary.Inlines.Add(new Run(headline) { FontSize = 16, FontWeight = FontWeights.SemiBold,
                Foreground = AccessibleBrush(failures > 0 ? NoticeDanger : review > 0 ? NoticeWarning : NoticeSuccess) });
            summary.Inlines.Add(new LineBreak());
            summary.Inlines.Add(new Run(notice) { FontSize = 12 });
            string[] order = { "FAIL", "WARN", "NOT TESTED", "INFO", "PASS" };
            foreach (var row in order.SelectMany(wanted => rows.Where(item => Text(item, "Status") == wanted))) {
                string name = Text(row, "Name"), state = Text(row, "Status"), detail = Text(row, "Detail");
                Brush color = state == "PASS" ? NoticeSuccess : state == "FAIL" ? NoticeDanger :
                    state == "WARN" || state == "NOT TESTED" ? NoticeWarning : NoticeInfo;
                var header = new DockPanel();
                var badge = new Border { Width = 86, Padding = new Thickness(4, 1, 4, 1), Margin = new Thickness(0, 0, 8, 0),
                    VerticalAlignment = VerticalAlignment.Center,
                    CornerRadius = new CornerRadius(4), BorderThickness = new Thickness(1), BorderBrush = AccessibleBrush(color),
                    Child = new TextBlock { Text = state, FontSize = 11, HorizontalAlignment = HorizontalAlignment.Center,
                        Foreground = AccessibleBrush(color), FontWeight = FontWeights.SemiBold } };
                header.Children.Add(badge);
                var lines = new StackPanel();
                lines.Children.Add(new TextBlock { Text = name, TextWrapping = TextWrapping.Wrap,
                    FontWeight = state == "PASS" ? FontWeights.Normal : FontWeights.SemiBold });
                object fixValue;
                string fix = state != "PASS" && row.TryGetValue("Fix", out fixValue) ? Convert.ToString(fixValue) : "";
                if (!String.IsNullOrWhiteSpace(fix))
                {
                    // Problems show a one-line reason and the fix without expanding; the full text stays below.
                    int end = detail.IndexOf(". ", StringComparison.Ordinal);
                    lines.Children.Add(new TextBlock { Text = end < 0 ? detail : detail.Substring(0, end + 1),
                        TextWrapping = TextWrapping.Wrap, FontSize = 12.5 });
                    lines.Children.Add(new TextBlock { Text = "How to fix: " + fix, TextWrapping = TextWrapping.Wrap,
                        FontSize = 12.5, Foreground = AccessibleBrush(NoticeInfo) });
                }
                header.Children.Add(lines);
                var expander = new Expander { Header = header, HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Margin = new Thickness(0, 3, 0, 3),
                    Content = new TextBlock { Text = detail, TextWrapping = TextWrapping.Wrap,
                        Margin = new Thickness(24, 4, 8, 8), LineHeight = 20 } };
                AutomationProperties.SetName(expander, name + ": " + state);
                AutomationProperties.SetHelpText(expander, String.IsNullOrWhiteSpace(fix) ? detail : "How to fix: " + fix + " " + detail);
                list.Items.Add(expander);
            }
        }

        private void ShowProgress(Dictionary<string, object> data)
        {
            object raw;
            if (!data.TryGetValue("Steps", out raw) || !(raw is IEnumerable))
                throw new InvalidDataException("Missing bridge field: Steps");
            var steps = ((IEnumerable)raw).Cast<Dictionary<string, object>>().ToList();
            stepList.Children.Clear();
            string headline = "";
            bool failed = false;
            for (int index = 0; index < steps.Count; index++) {
                string name = Text(steps[index], "Name"), state = Text(steps[index], "State");
                string mark = state == "Done" ? "\u2713" : state == "Failed" ? "\u2715" : state == "Waiting" ? "\u25CB" : "\u25CF";
                Brush color = state == "Done" ? NoticeSuccess : state == "Failed" ? NoticeDanger :
                    state == "Waiting" ? NoticeInfo : NoticeWarning;
                var line = new TextBlock { Text = mark + "  " + (index + 1) + ". " + name + " - " + state, TextWrapping = TextWrapping.Wrap,
                    FontSize = 12.5, Margin = new Thickness(0, 0, 8, 4), Foreground = AccessibleBrush(color),
                    FontWeight = state == "Waiting" || state == "Done" ? FontWeights.Normal : FontWeights.SemiBold };
                stepList.Children.Add(line);
                string position = "step " + (index + 1) + " of " + steps.Count + ": " + name;
                if (state == "Failed") { failed = true; headline = "Setup failed at " + position; }
                else if (state == "In progress") headline = "Installing - " + position;
                else if (state == "Restarting") headline = "Restarting - next is " + position;
            }
            progress.Foreground = SystemParameters.HighContrast ? SystemColors.HighlightBrush : failed ? NoticeDanger : NoticeSuccess;
            status.Inlines.Clear();
            if (!hasState) {
                status.Text = "Setup has not started.\nProgress and logs appear here once installation begins.";
                return;
            }
            if (headline.Length == 0) headline = completed ? "Setup completed" : "Setup is waiting to start";
            status.Inlines.Add(new Run(headline) { FontWeight = FontWeights.SemiBold, FontSize = 15,
                Foreground = AccessibleBrush(failed ? NoticeDanger : completed ? NoticeSuccess : NoticeInfo) });
            status.Inlines.Add(new LineBreak());
            if (failed) {
                status.Inlines.Add(new Run("Fix the error shown below, then select Resume saved setup."));
                status.Inlines.Add(new LineBreak());
            }
            status.Inlines.Add(new Run(Text(data, "Summary")));
        }

        private static void SetReport(TextBlock target, string text)
        {
            target.Inlines.Clear();
            var lines = text.Replace("\r\n", "\n").Split('\n');
            for (int index = 0; index < lines.Length; index++) {
                string line = lines[index];
                Brush color = SystemColors.WindowTextBrush;
                if (line.StartsWith("[PASS]", StringComparison.Ordinal)) color = NoticeSuccess;
                else if (line.StartsWith("[FAIL]", StringComparison.Ordinal) ||
                    line.StartsWith("Checks failed or incomplete", StringComparison.Ordinal)) color = NoticeDanger;
                else if (line.StartsWith("[NOT TESTED]", StringComparison.Ordinal) ||
                    line.StartsWith("[WARN]", StringComparison.Ordinal) ||
                    line.Contains("NOT TESTED") || line.Contains("LAB OVERRIDE")) color = NoticeWarning;
                var run = new Run(line + (index < lines.Length - 1 ? "\r\n" : "")) { Foreground = AccessibleBrush(color) };
                if (line.StartsWith("[", StringComparison.Ordinal)) run.FontWeight = FontWeights.SemiBold;
                target.Inlines.Add(run);
            }
        }

        private static string Value(ComboBox box)
        {
            var selected = box.SelectedItem as Choice;
            return selected == null ? "" : selected.Value;
        }

        private static void SelectChoice(ComboBox box, string value)
        {
            foreach (Choice choice in box.Items)
                if (choice.Value == value) { box.SelectedItem = choice; return; }
            throw new InvalidDataException("Saved choice is not present in the UI: " + value);
        }

        public static string Quote(string text) { return "'" + text.Replace("'", "''") + "'"; }
        public static string Encode(string text) { return Convert.ToBase64String(Encoding.Unicode.GetBytes(text)); }

        private static string Text(Dictionary<string, object> data, string key)
        {
            object value;
            if (!data.TryGetValue(key, out value)) throw new InvalidDataException("Missing bridge field: " + key);
            return Convert.ToString(value);
        }

        private static bool Flag(Dictionary<string, object> data, string key)
        {
            object value;
            if (!data.TryGetValue(key, out value) || !(value is bool)) throw new InvalidDataException("Invalid bridge flag: " + key);
            return (bool)value;
        }

        private Task<Dictionary<string, object>> ReadBridge(string mode)
        {
            return ReadBridgeOptions(mode, "");
        }

        private async Task<Dictionary<string, object>> ReadBridgeOptions(string mode, string options)
        {
            return await Task.Run(async delegate
            {
                var command = "& " + Quote(Path.Combine(folder, "SetupBridge.ps1")) + " -Mode " + Quote(mode);
                if (!String.IsNullOrEmpty(options)) command += " -OptionsJson " + Quote(options);
                var info = new ProcessStartInfo(powershell, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + Encode(command));
                info.UseShellExecute = false; info.CreateNoWindow = true;
                info.RedirectStandardOutput = true; info.RedirectStandardError = true;
                info.StandardOutputEncoding = Encoding.UTF8; info.StandardErrorEncoding = Encoding.UTF8;
                using (var process = Process.Start(info))
                {
                    if (process == null) throw new InvalidOperationException("Could not start PowerShell bridge.");
                    var outputTask = process.StandardOutput.ReadToEndAsync();
                    var errorTask = process.StandardError.ReadToEndAsync();
                    if (!process.WaitForExit(60000))
                    {
                        process.Kill();
                        throw new TimeoutException("PowerShell bridge exceeded 60 seconds. Refresh to retry.");
                    }
                    var output = await outputTask;
                    var error = await errorTask;
                    if (process.ExitCode != 0) throw new InvalidOperationException("PowerShell bridge failed:\n" + error);
                    var data = new JavaScriptSerializer { MaxJsonLength = 4 * 1024 * 1024 }.DeserializeObject(output) as Dictionary<string, object>;
                    if (data == null) throw new InvalidDataException("Invalid bridge JSON.");
                    return data;
                }
            });
        }

        private async Task LoadMetadata()
        {
            try
            {
                foreach (var name in new[] { "SetupBridge.ps1", @"GuestSetup\Setup-Server.ps1", @"GuestSetup\Resume-Setup.ps1",
                    @"GuestSetup\Setup-Releases.psm1", @"GuestSetup\Setup-State.psm1", @"GuestSetup\Setup-Monitoring.psm1", @"GuestSetup\README.md" })
                    if (!File.Exists(Path.Combine(folder, name))) throw new FileNotFoundException("Keep the full extracted package together: " + name);
                var data = await ReadBridge("Metadata");
                serverAllowed = Flag(data, "ServerAllowed");
                clientOs = Flag(data, "ClientOs");
                legacySsms = Flag(data, "LegacySsms");
                joinedDomain = Flag(data, "JoinedDomain");
                detectedDomain = Text(data, "Domain");
                computerName = Text(data, "ComputerName");
                machine.Text = Text(data, "Os") + " | " + Text(data, "Account");
                var items = data["Releases"] as IEnumerable;
                if (items == null) throw new InvalidDataException("Missing release metadata.");
                foreach (var item in items)
                {
                    var release = item as Dictionary<string, object>;
                    if (release == null) throw new InvalidDataException("Invalid release metadata.");
                    var key = Text(release, "Version");
                    releases.Add(key, release);
                    string label = key == "2020-RTW" ? "2020 RTW" : key == "2020" ? "2020 Update 1.2" :
                        key == "2020.0.1" ? "2020.0.1 serviced" : key == "2020.0.2" ? "2020.0.2 serviced" :
                        key == "2020.1" ? "2020 Update 1" : key == "2020.1.1" ? "2020 Update 1.1" :
                        key == "2022.0.1" ? "2022.0.1 serviced" :
                        key == "2022-RTW" ? "2022 RTW" : key == "2022.1" ? "2022 Update 1" : key == "2022" ? "2022 Update 2" :
                        key == "26H2-RC" ? "26H2 preview" : key;
                    version.Items.Add(new Choice(key, label + " / SQL " + Text(release, "SqlYear") +
                        (Flag(release, "Supported") ? "" : " (unsupported)")));
                }
                metadataReady = true;
                foreach (Choice choice in version.Items)
                    if (Flag(releases[choice.Value], "Supported")) version.SelectedItem = choice;
                if (version.SelectedIndex < 0)
                    foreach (Choice choice in version.Items)
                        if (choice.Value == "25H2") version.SelectedItem = choice;
                if (version.SelectedIndex < 0) version.SelectedIndex = 0;
                UpdateMembership();
                if (!serverAllowed) errors.Text = "A supported Windows Server or Windows 10/11 lab VM (not a domain controller) is required.";
            }
            catch (Exception ex) { errors.Text = "VM metadata could not be loaded: " + ex.Message; }
            UpdateButtons();
        }

        private void UpdateOptions()
        {
            if (!metadataReady) return;
            updatingOptions = true;
            try {
            string oldPatch = Value(patch);
            patch.Items.Clear();
            bool releaseCandidate = Value(version) == "26H2-RC";
            if (!releaseCandidate) patch.Items.Add(new Choice("Latest", "Latest executable patch"));
            patch.Items.Add(new Choice("Skip", releaseCandidate ? "No RC patches published in this catalog" : "Skip patch (security gaps possible)"));
            Dictionary<string, object> release;
            if (releases.TryGetValue(Value(version), out release))
            {
                foreach (Dictionary<string, object> item in (IEnumerable)release["Patches"])
                    if (Flag(item, "Installable")) patch.Items.Add(new Choice(Text(item, "Number"), "Patch " + Text(item, "Number")));
            }
            patch.SelectedIndex = 0;
            foreach (Choice choice in patch.Items) if (choice.Value == oldPatch) patch.SelectedItem = choice;
            if (Value(components) == "SqlOnly") { SelectChoice(patch, "Skip"); email.SelectedIndex = 1; }
            if (legacySsms) email.SelectedIndex = 1;
            instance.IsEnabled = !hasState && Value(components) == "DevOpsOnly";
            if (Value(components) != "DevOpsOnly") instance.Text = "localhost";
            UpdateNotes(); UpdateButtons();
            }
            finally { updatingOptions = false; }
        }

        private void UpdateNotes()
        {
            notes.Inlines.Clear();
            noticeCount = 0; blockers.Text = ""; blockers.ToolTip = null; blockerRow.Visibility = Visibility.Collapsed;
            safetySummary.Text = "LAB ONLY | Automatic reboots | No backups" +
                (unsupportedOs.IsChecked == true ? " | Unsupported OS override selected" : "") +
                (Value(version) == "26H2-RC" ? " | Pre-release RC selected" : "");
            if (unsupportedOs.IsChecked == true)
                AddNotice("WARNING - Unsupported OS override", "You accept an unsupported OS version/build. Installation may fail or be unsupported. This acknowledgement is saved for reboot/resume. Architecture, edition, domain-controller, IIS, SQL and account checks still apply.", NoticeDanger);
            Dictionary<string, object> release;
            bool found = releases.TryGetValue(Value(version), out release);
            if (found && !Flag(release, "Supported"))
            {
                bool canOverride = Flag(release, "CanOverrideOs");
                AddNotice("ATTENTION - OS compatibility", Text(release, "UnsupportedReason"), NoticeWarning,
                    canOverride && !hasState && unsupportedOs.IsChecked != true ?
                        "This version is not supported on this OS. Pick another version, or select \"Try unsupported OS\"." : null);
                if (!canOverride)
                    AddNotice("BLOCKED - Prerequisite cannot be overridden", Text(release, "OverrideBlockedReason"), NoticeDanger,
                        "BLOCKED: " + Text(release, "OverrideBlockedReason"));
            }
            if (Value(version) == "26H2-RC")
                AddNotice("CAUTION - 26H2 Release Candidate", "Pre-release for disposable test deployments, not the final release. No standalone RC patches are cataloged; 25H2 patches do not apply. This workflow supports fresh setup only, not RC-to-final upgrades.", NoticeWarning);
            else if (Value(patch) == "Skip")
                AddNotice("CAUTION - Security patches skipped", "Skipping patches can leave security fixes missing.", NoticeWarning);
            if (Value(version) == "2022.1")
                AddNotice("CAUTION - Older Update 1 release", "Older Update 1 release for controlled lab reproduction; later Update 2 security fixes are not included.", NoticeWarning);
            if (Value(version) == "2020.1" || Value(version) == "2020.1.1")
                AddNotice("CAUTION - Older Update 1 servicing branch", "Isolated lab reproduction only; later release/security fixes are not included. Only patches for the exact selected version apply.", NoticeWarning);
            if (Value(version) == "2020-RTW" || Value(version) == "2022-RTW")
                AddNotice("CAUTION - Original RTW release", "Isolated lab reproduction only. Even the latest RTW patch lacks later release/security fixes. Only RTW-specific patches apply; choose Skip for an unpatched RTW reproduction.", NoticeWarning);
            if (Value(version) == "2020.0.1" || Value(version) == "2020.0.2" || Value(version) == "2022.0.1")
                AddNotice("CAUTION - Older serviced base release", "Isolated lab reproduction only. Not the original RTW binaries; later Update 1/Update 2 security fixes are not included.", NoticeWarning);
            if (legacySsms)
                AddNotice("CAUTION - Windows 10 limitations", "Windows 10 uses archived SSMS 20.2.1, not SSMS 22; review security requirements. SMTP capture is unavailable because its .NET 10 runtime does not support every Windows 10 lab version.", NoticeWarning);
            if (clientOs)
                AddNotice("INFO - Client Windows lab", "Client Windows: evaluation/personal use only; no DevOps Proxy. Check Windows lifecycle/ESU requirements. IIS prerequisites can require a reboot.", NoticeInfo);
            if (Value(joinMode) == "Domain" && !joinedDomain)
                AddNotice("WARNING - Domain membership required", "Domain mode requires an AD-domain-joined VM. Microsoft Entra ID join or company sign-in alone is not sufficient. For a non-AD-domain-joined VM, select Workgroup and use an organization-approved local administrator account with a password, not a PIN.", NoticeWarning,
                    "Domain mode needs an AD-domain-joined VM.");
            if (Value(joinMode) == "Workgroup")
            {
                AddNotice("WARNING - Workgroup account requirements", "Run setup as an organization-approved local administrator (VMNAME\\username) with a password, not a PIN. Microsoft Entra ID/AzureAD or domain accounts on a non-AD-domain-joined VM are not supported by this workflow. Automatic reboot/resume requires password-based Task Scheduler logon. Company sign-in alone does not make the VM AD-domain joined.", NoticeWarning);
                AddNotice("INFO - Workgroup prerequisites", "Private networking is not required to install. Automatic HTTPS/Git SSH firewall rules remain Private/LocalSubnet only; remote access on Public networks needs explicitly approved firewall and Azure NSG rules. Setup does not change network profiles. Custom DNS must already point to this VM; remote clients must trust the certificate.", NoticeInfo);
            }
            if (found)
            {
                string selectedPatch = Value(patch);
                if (selectedPatch == "Latest" && release.ContainsKey("LatestPatchNumber"))
                    selectedPatch = Text(release, "LatestPatchNumber");
                foreach (Dictionary<string, object> item in (IEnumerable)release["Patches"])
                {
                    if (Text(item, "Number") == selectedPatch && !String.IsNullOrWhiteSpace(Text(item, "Notes")))
                        AddNotice("CAUTION - Selected patch", Text(item, "Notes"), NoticeWarning);
                    if (Value(version) == "2020.0.2" && Value(components) != "SqlOnly" && !Flag(item, "Installable"))
                        AddNotice("MANUAL STEPS REQUIRED - Patch " + Text(item, "Number"), Text(item, "Notes"), NoticeWarning);
                }
            }
            AddNotice("INFO - Patch selection", "Only supported executable patches are offered. 2020.1.2 Patch 10 and 2020.0.2 Patch 6 require manual task uploads and are excluded.", NoticeInfo);
            importantNotices.Header = "Important notices (" + noticeCount + ")";
        }

        private void AddNotice(string title, string message, Brush accent, string blocker = null)
        {
            noticeCount++;
            if (blocker != null)
            {
                blockers.Text += (blockers.Text.Length == 0 ? "" : "\n") + blocker;
                blockers.ToolTip = (blockers.ToolTip == null ? "" : blockers.ToolTip + "\n") + message;
                blockerRow.Visibility = Visibility.Visible;
            }
            if (notes.Inlines.Count != 0)
            {
                notes.Inlines.Add(new LineBreak());
                notes.Inlines.Add(new LineBreak());
            }
            notes.Inlines.Add(new Run(title) { FontWeight = FontWeights.SemiBold, Foreground = AccessibleBrush(accent) });
            notes.Inlines.Add(new LineBreak());
            notes.Inlines.Add(new Run(message));
        }

        private void UpdateMembership()
        {
            if (!metadataReady) return;
            if (!hasState)
            {
                SelectChoice(joinMode, joinedDomain ? "Domain" : "Workgroup");
                domain.Text = joinedDomain ? detectedDomain : "";
                dnsHostName.Text = joinedDomain ?
                    (computerName + "." + detectedDomain).ToLowerInvariant() : computerName.ToLowerInvariant();
            }
            UpdateNotes(); UpdateButtons();
        }

        private bool ConsoleActive()
        {
            return console != null && !console.HasExited;
        }

        private void UpdateButtons()
        {
            start.Visibility = license.Visibility = readiness.Visibility = hasState ? Visibility.Collapsed : Visibility.Visible;
            resume.Visibility = hasState && !completed ? Visibility.Visible : Visibility.Collapsed;
            progress.Visibility = refreshNote.Visibility = hasState || ConsoleActive() ? Visibility.Visible : Visibility.Collapsed;
            health.Visibility = completed ? Visibility.Visible : Visibility.Collapsed;
            openDevOps.Visibility = String.IsNullOrEmpty(devOpsUrl) ? Visibility.Collapsed : Visibility.Visible;
            openMail.Visibility = String.IsNullOrEmpty(mailUrl) ? Visibility.Collapsed : Visibility.Visible;
            export.IsEnabled = !exporting;
            readiness.IsEnabled = metadataReady && snapshotReady && !hasState && !checking && !ConsoleActive();
            health.IsEnabled = snapshotReady && hasState && completed && !checking && !ConsoleActive();
            openDevOps.IsEnabled = snapshotReady && completed && !String.IsNullOrEmpty(devOpsUrl);
            openMail.IsEnabled = snapshotReady && completed && !String.IsNullOrEmpty(mailUrl);
            Dictionary<string, object> release;
            bool found = releases.TryGetValue(Value(version), out release);
            bool supported = found && Flag(release, "Supported");
            bool canOverrideOs = found && Flag(release, "CanOverrideOs");
            if (!hasState && unsupportedOs.IsChecked == true && !canOverrideOs) strictOs.IsChecked = true;
            bool osAllowed = supported || (unsupportedOs.IsChecked == true && canOverrideOs);
            bool membershipMatches = Value(joinMode) == "Domain" ? joinedDomain : !joinedDomain;
            start.IsEnabled = metadataReady && serverAllowed && membershipMatches && snapshotReady && !hasState && osAllowed &&
                license.IsChecked == true && !ConsoleActive() && !checking;
            resume.IsEnabled = snapshotReady && canResume && !ConsoleActive() && !checking;
            version.IsEnabled = components.IsEnabled = license.IsEnabled = !hasState && !ConsoleActive() && !checking;
            joinMode.IsEnabled = false;
            domain.IsEnabled = metadataReady && !hasState && !ConsoleActive() && Value(joinMode) == "Domain";
            dnsHostName.IsEnabled = !hasState && !ConsoleActive() && !checking && Value(joinMode) == "Workgroup";
            instance.IsEnabled = !hasState && !ConsoleActive() && !checking && Value(components) == "DevOpsOnly";
            strictOs.IsEnabled = !hasState && !ConsoleActive() && !checking;
            unsupportedOs.IsEnabled = !hasState && !ConsoleActive() && !checking && canOverrideOs;
            patch.IsEnabled = !hasState && !ConsoleActive() && !checking && Value(components) != "SqlOnly" && Value(version) != "26H2-RC";
            email.IsEnabled = !hasState && !ConsoleActive() && !checking && Value(components) != "SqlOnly" && !legacySsms;
            var needed = new List<string>();
            if (!hasState && metadataReady && snapshotReady) {
                if (!serverAllowed) needed.Add("a supported lab VM");
                if (!membershipMatches) needed.Add("matching domain membership");
                if (!osAllowed) needed.Add(canOverrideOs ? "supported version or OS override" : "supported version");
                if (license.IsChecked != true) needed.Add("license acceptance");
                if (ConsoleActive()) needed.Add("the open setup console to be closed");
            }
            startHint.Text = !hasState && !(metadataReady && snapshotReady) ? "Checking this PC..." :
                needed.Count > 0 ? "Still needed to start: " + String.Join(", ", needed.ToArray()) + "." :
                !hasState && readinessFailures > 0 ? "Readiness found problems, so setup may stop." : "";
        }

        private async Task RefreshSnapshot()
        {
            if (refreshing || checking) return;
            refreshing = true; refresh.IsEnabled = false;
            try
            {
                if (!metadataReady) await LoadMetadata();
                var data = await ReadBridge("Snapshot");
                bool firstSnapshot = !snapshotReady;
                bool wasCompleted = completed;
                snapshotReady = true; hasState = Flag(data, "HasState"); canResume = Flag(data, "CanResume");
                completed = hasState && Text(data, "Status") == "Completed";
                if (completed && (firstSnapshot || !wasCompleted)) detailTabs.SelectedIndex = 2;
                else if (hasState && (firstSnapshot || wasCompleted)) detailTabs.SelectedIndex = 1;
                if (hasState && metadataReady)
                {
                    SelectChoice(version, Text(data, "Version"));
                    SelectChoice(components, Text(data, "Components"));
                    SelectChoice(joinMode, Text(data, "JoinMode"));
                    SelectChoice(patch, Text(data, "PatchSelection"));
                    SelectChoice(email, Text(data, "Email"));
                    domain.Text = Text(data, "DomainName");
                    dnsHostName.Text = Text(data, "DnsHostName");
                    if (Flag(data, "AllowUnsupportedOs")) unsupportedOs.IsChecked = true;
                    else strictOs.IsChecked = true;
                    UpdateNotes();
                }
                ShowProgress(data);
                string savedDashboard = Text(data, "Dashboard");
                string shownDashboard = new TextRange(dashboard.ContentStart, dashboard.ContentEnd).Text;
                // Keep health results already on screen; refresh only replaces the placeholder.
                if (!completed) SetReport(dashboard, EmptyResults);
                else if (shownDashboard == EmptyResults) SetReport(dashboard, savedDashboard);
                if (!completed) healthChecks.Items.Clear();
                devOpsUrl = completed ? Text(data, "DevOpsUrl") : ""; mailUrl = completed ? Text(data, "MailUrl") : "";
                progress.Value = Convert.ToDouble(data["Progress"]);
                errors.Text = Text(data, "Error");
                if (metadataReady && !serverAllowed) errors.Text += "\nA supported Windows Server or Windows 10/11 lab VM (not a domain controller) is required.";
                else if (metadataReady && (Value(joinMode) == "Domain" ? !joinedDomain : joinedDomain))
                    errors.Text += "\nSaved setup membership does not match this VM. Saved settings are preserved; the UI does not join/unjoin domains.";
                logs.Text = Text(data, "Logs");
                logs.ScrollToEnd();
                UpdateOptions();
                if (Text(data, "Status") == "Completed")
                {
                    timer.Stop();
                    refreshNote.Text = "Setup completed. Automatic refresh stopped. Use Refresh to check status again.";
                }
                else if (!windowClosed)
                {
                    timer.Start();
                    refreshNote.Text = AutoRefreshMessage;
                }
            }
            catch (Exception ex)
            {
                snapshotReady = false;
                errors.Text = "Monitoring failed (no success assumed): " + ex.Message;
            }
            finally { refreshing = false; refresh.IsEnabled = true; UpdateButtons(); }
        }

        private void InvalidateReadiness()
        {
            if (!readinessRan || checking || updatingOptions) return;
            readinessChecks.Items.Clear();
            SetReport(readinessReport, "Options changed or not yet checked. Select Check readiness. Installation always rechecks prerequisites.");
            if (readinessFailures != 0) { readinessFailures = 0; UpdateButtons(); }
        }

        private async Task RunChecks(bool currentHealth)
        {
            if (checking || refreshing || ConsoleActive()) return;
            detailTabs.SelectedIndex = currentHealth ? 2 : 0;
            if (!currentHealth) { readinessRan = true; readinessFailures = 0; }
            var busy = currentHealth ? healthBusy : readinessBusy;
            busy.Visibility = Visibility.Visible;
            checking = true; UpdateButtons();
            try
            {
                string options = "";
                if (!currentHealth)
                    options = new JavaScriptSerializer().Serialize(new Dictionary<string, object> {
                        { "Version", Value(version) }, { "Components", Value(components) }, { "Patch", Value(patch) },
                        { "Email", Value(email) }, { "JoinMode", Value(joinMode) }, { "DomainName", domain.Text.Trim() },
                        { "DnsHostName", dnsHostName.Text.Trim().ToLowerInvariant() }, { "SqlInstance", instance.Text.Trim() },
                        { "AllowUnsupportedOs", unsupportedOs.IsChecked == true }
                    });
                var target = currentHealth ? dashboard : readinessReport;
                var checks = currentHealth ? healthChecks : readinessChecks;
                checks.Items.Clear();
                SetReport(target, "Checking (read-only)...");
                var data = await ReadBridgeOptions(currentHealth ? "Health" : "Readiness", options);
                if (!windowClosed) SetCheckResults(target, checks, data);
                if (!currentHealth) readinessFailures = (int)data["Failed"];
            }
            catch (Exception ex)
            {
                SetReport(currentHealth ? dashboard : readinessReport, "Checks failed or incomplete (no success assumed): " + ex.Message);
            }
            finally { busy.Visibility = Visibility.Collapsed; checking = false; UpdateButtons(); }
        }

        private string BuildLauncherCommand(bool retry)
        {
            string script = Path.Combine(folder, @"GuestSetup\Setup-Server.ps1");
            string command = "& " + Quote(script);
            if (retry) return command + " -Resume -Confirm:$false";
            if ((Value(joinMode) == "Domain" && String.IsNullOrWhiteSpace(domain.Text)) ||
                String.IsNullOrWhiteSpace(instance.Text) || String.IsNullOrWhiteSpace(dnsHostName.Text))
                throw new InvalidOperationException("Enter the hostname, local SQL instance and (in Domain mode) existing domain.");
            return command + " -Version " + Quote(Value(version)) + " -Components " + Quote(Value(components)) +
                " -Patch " + Quote(Value(patch)) + " -Email " + Quote(Value(email)) +
                " -JoinMode " + Quote(Value(joinMode)) + " -DnsHostName " + Quote(dnsHostName.Text.Trim()) +
                (Value(joinMode) == "Domain" ? " -DomainName " + Quote(domain.Text.Trim()) : "") +
                " -SqlInstance " + Quote(instance.Text.Trim()) +
                (unsupportedOs.IsChecked == true ? " -AllowUnsupportedOs" : "") +
                " -AcceptLicenseTerms -Confirm:$false";
        }

        private async Task ExportDiagnostics()
        {
            if (exporting) return;
            exporting = true; UpdateButtons();
            try
            {
                var data = await ReadBridge("Diagnostics");
                if (windowClosed) return;
                string buildVersion = FileVersionInfo.GetVersionInfo(typeof(SetupWindow).Assembly.Location).ProductVersion;
                var editor = new TextBox
                {
                    Text = "Application version: " + buildVersion + "\r\n" + Text(data, "Report"),
                    AcceptsReturn = true, AcceptsTab = true, TextWrapping = TextWrapping.NoWrap,
                    VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
                    FontFamily = new FontFamily("Consolas")
                };
                var preview = new Window
                {
                    Owner = this, Title = "Review diagnostics before saving", Width = 900, Height = 650,
                    MinWidth = 600, MinHeight = 400, WindowStartupLocation = WindowStartupLocation.CenterOwner
                };
                var panel = new DockPanel { Margin = new Thickness(12) };
                var warning = new TextBlock
                {
                    Text = "Redaction is best-effort, not a guarantee. Review and edit this text before saving or sharing it. Nothing is uploaded.",
                    TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 8)
                };
                DockPanel.SetDock(warning, Dock.Top); panel.Children.Add(warning);
                var buttons = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
                var save = new Button { Content = "Save reviewed report...", Padding = new Thickness(12, 6, 12, 6), IsDefault = true };
                var cancel = new Button { Content = "Cancel", Padding = new Thickness(12, 6, 12, 6), Margin = new Thickness(8, 0, 0, 0), IsCancel = true };
                save.Click += delegate { preview.DialogResult = true; };
                buttons.Children.Add(save); buttons.Children.Add(cancel);
                DockPanel.SetDock(buttons, Dock.Bottom); panel.Children.Add(buttons); panel.Children.Add(editor);
                preview.Content = panel;
                if (preview.ShowDialog() != true) return;
                var dialog = new Microsoft.Win32.SaveFileDialog
                {
                    Title = "Save reviewed diagnostics", Filter = "Text report (*.txt)|*.txt",
                    DefaultExt = ".txt", AddExtension = true, OverwritePrompt = true,
                    FileName = "AdoServerLabAutoOrchestrator-diagnostics-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss") + ".txt"
                };
                if (dialog.ShowDialog(this) != true) return;
                File.WriteAllText(dialog.FileName, editor.Text, new UTF8Encoding(false));
                MessageBox.Show("Diagnostics saved locally:\n" + dialog.FileName, "Diagnostics saved", MessageBoxButton.OK, MessageBoxImage.Information);
            }
            catch (Exception ex) { MessageBox.Show(ex.Message, "Could not export diagnostics", MessageBoxButton.OK, MessageBoxImage.Error); }
            finally { exporting = false; UpdateButtons(); }
        }

        private void Launch(bool retry)
        {
            try
            {
                if (ConsoleActive()) throw new InvalidOperationException("The launcher console is still open. Follow its prompt/output first.");
                string command = BuildLauncherCommand(retry);
                string warning = retry ? "Retry the saved plan after repairing its failure? Required reboots are automatic." :
                    "Install the selected software on this VM? Reboots are automatic and no backups are created.\n\nEnter your Windows password in the PowerShell console that opens.";
                if (unsupportedOs.IsChecked == true) warning += "\n\nLAB OVERRIDE: You accept an unsupported OS version/build. Installation may fail or be unsupported. Other prerequisite checks and Microsoft installer checks remain active.";
                if (MessageBox.Show(warning,
                    "Approve setup", MessageBoxButton.OKCancel, MessageBoxImage.Warning) != MessageBoxResult.OK) return;
                command = "$ErrorActionPreference='Stop'; try { " + command +
                    "; Write-Host 'Launcher finished. Check the UI saved status for installation progress; you may now close this console.' } catch { Write-Error -ErrorRecord $_ -ErrorAction Continue }";
                var info = new ProcessStartInfo(powershell, "-NoProfile -NoExit -ExecutionPolicy Bypass -EncodedCommand " + Encode(command));
                info.UseShellExecute = true; info.WorkingDirectory = folder;
                if (console != null) console.Dispose();
                console = Process.Start(info);
                if (console == null) throw new InvalidOperationException("PowerShell console did not start.");
                detailTabs.SelectedIndex = 1;
                status.Text = "Launcher console opened, NOT installation completion. Follow the console password prompt and any errors.";
                UpdateButtons();
            }
            catch (Exception ex) { MessageBox.Show(ex.Message, "Could not launch setup", MessageBoxButton.OK, MessageBoxImage.Error); }
        }

        private static void OpenPath(string path)
        {
            try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); }
            catch (Exception ex) { MessageBox.Show(ex.Message, "Could not open documentation", MessageBoxButton.OK, MessageBoxImage.Error); }
        }
    }
}
