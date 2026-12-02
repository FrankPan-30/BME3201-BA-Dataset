classdef EMGIMUDashboard < handle
    % CH1 at 2 kSPS and three IMUs, sharing one serial connection.
    % CH2..6 have no fabricated samples. Human-interface validation is separate.
    properties (SetAccess=private)
        Figure
        EMGCount=0
        IMUCount=0
        SensorCounts=zeros(1,3)
        InvalidLines=0
        MissingEMG=0
        MissingIMU=0
        Metrics
        StartupCalibrationFile=''
        StartupCalibrationError=''
    end
    properties (Access=private)
        Device=[]
        RenderTimer=[]
        Clock
        Pending=''
        Synchronizing=true
        Closing=false
        Frozen=false
        PreferredPort='COM3'
        LastMessage='Bench acquisition. Human interface not validated.'
        Diagnostics={}
        LastStats=''
        IMUReadFailures=zeros(1,3)
        IMUReadRetries=zeros(1,3)
        LastRx=[-Inf -Inf]
        SensorRx=[-Inf -Inf -Inf]
        RawTimes=[-1 -1]
        Wraps=[0 0]
        Offset=NaN
        Segment=1
        LastADC=-1
        LastIMU=-1
        LastMode='?'
        EMG=nan(120000,6)
        ET=zeros(120000,1)
        EH=zeros(120000,1)
        EI=zeros(120000,1)
        EB=zeros(120000,1)
        ES=zeros(120000,1)
        EM=repmat('?',120000,1)
        IMU=nan(30000,18)
        IT=zeros(30000,1)
        IH=zeros(30000,1)
        II=zeros(30000,1)
        IM=zeros(30000,1)
        IS=zeros(30000,1)
        PortMenu
        ConnectButton
        FreezeButton
        ModeMenu
        WindowMenu
        StatusLabel
        ModeLabel
        Footer
        ChannelLabels
        ChannelStatus
        EAxes
        ELines
        IAxes
        ILines
        ILabels
        IStatus
        MetricsView
        BodyView
        Tabs
        DeskTab
        BodyTab
        AdvancedFigure=[]
        AdvancedView=[]
        TestKind='none'
        TestFirstIMU=1
        ViewMode='full'
    end
    methods
        function app=EMGIMUDashboard(port,autoConnect,visibility,viewMode)
            if nargin<1,port='COM3';end
            if nargin<2,autoConnect=true;end
            if nargin<3,visibility='on';end
            if nargin<4,viewMode='full';end
            if ~ismember(viewMode,{'full','fixture','body'}),error('Unknown dashboard view mode');end
            app.ViewMode=char(viewMode);
            app.PreferredPort=char(port);app.Clock=tic;app.Metrics=SensorMetrics();
            calibrationFile=fullfile(emg_imu_results_dir(),'sensor_calibration.json');
            if isfile(calibrationFile)
                try
                    app.Metrics.loadCalibration(calibrationFile);app.StartupCalibrationFile=calibrationFile;
                catch err
                    app.StartupCalibrationError=err.message;warning('IMU:StartupCalibration','%s',err.message);
                end
            end
            app.buildUI(visibility);app.refreshPorts();
            app.RenderTimer=timer('ExecutionMode','fixedSpacing','Period',0.15,'BusyMode','drop', ...
                'TimerFcn',@(~,~)app.render(),'ErrorFcn',@(~,~)app.renderError());
            start(app.RenderTimer);if autoConnect,app.connect();end
        end
        function connect(app)
            if ~isempty(app.Device),app.disconnect();return;end
            candidate=[];
            try
                candidate=serialport(char(app.PortMenu.Value),921600,'Timeout',0.5);
                configureTerminator(candidate,'LF');flush(candidate);app.Pending='';app.Synchronizing=true;app.Device=candidate;
                app.ConnectButton.Text='Disconnect';app.PortMenu.Enable='off';app.ModeMenu.Enable='on';
                configureCallback(candidate,'byte',1024,@(s,~)app.receive(s));
                app.LastMessage='Receiving CH1 and IMUs. Select a bench mode above.';
            catch err
                if ~isempty(candidate),try,delete(candidate);catch,end,end
                app.Device=[];app.LastMessage=['Connection failed: ' err.message];
                app.ConnectButton.Text='Connect';app.PortMenu.Enable='on';app.ModeMenu.Enable='off';
            end
        end
        function disconnect(app)
            device=app.Device;app.Device=[];
            app.Metrics.cancelPoseReference('Disconnected; set a new reference after reconnecting');
            if ~isempty(device)
                try,configureCallback(device,'off');catch,end
                try,delete(device);catch,end
            end
            if ~app.Closing && isgraphics(app.Figure)
                app.ConnectButton.Text='Connect';app.PortMenu.Enable='on';app.ModeMenu.Enable='off';
                app.LastMessage='Disconnected. Recorded data retained.';
            end
        end
        function setMode(app,mode)
            if isempty(app.Device),return;end
            mode=char(mode);if ~ismember(mode,'TNE'),error('Unknown bench mode');end
            writeline(app.Device,mode);
            app.ModeMenu.Value=mode;app.LastMessage='Changing mode; waiting for register verification ...';
        end
        function s=getStatus(app)
            s=struct('Connected',~isempty(app.Device),'EMGSamples',app.EMGCount,'IMUFrames',app.IMUCount, ...
                'SensorSamples',app.SensorCounts,'InvalidLines',app.InvalidLines,'MissingEMG',app.MissingEMG, ...
                'MissingIMU',app.MissingIMU,'Mode',app.LastMode,'EMGRate',app.emgRate(), ...
                'LastStats',app.LastStats,'LastMessage',app.LastMessage,'LatestIMU',nan(3,6), ...
                'IMUReadFailures',app.IMUReadFailures,'IMUReadRetries',app.IMUReadRetries, ...
                'ActiveEMGMask',0,'LatestEMGCounts',nan(1,6),'RecentClipFraction',NaN);
            if app.IMUCount,s.LatestIMU=reshape(app.IMU(app.IMUCount,:),6,3)';end
            if app.EMGCount
                s.ActiveEMGMask=1;s.LatestEMGCounts=app.EMG(app.EMGCount,:);
                x=app.EMG(max(1,app.EMGCount-1999):app.EMGCount,1);
                s.RecentClipFraction=mean(abs(x)>=0.99*(2^23-1));
            end
            s.Metrics=app.Metrics.getStatus();
            s.StartupCalibrationFile=app.StartupCalibrationFile;s.StartupCalibrationError=app.StartupCalibrationError;
            s.SensorLive=~isempty(app.Device)&(toc(app.Clock)-app.SensorRx<2);
            if app.IMUCount,s.SensorLive=s.SensorLive&logical(bitget(uint8(app.IM(app.IMUCount)),1:3));end
            s.TestKind=app.TestKind;s.TestFirstIMU=app.TestFirstIMU;
            s.TestIMUFrames=max(0,app.IMUCount-app.TestFirstIMU+1);s.TestStartDeviceTime=Inf;
            if s.TestIMUFrames,s.TestStartDeviceTime=app.IT(app.TestFirstIMU);end
        end
        function markEvent(app,kind)
            if isempty(app.Device),error('Connect the sensors first.');end
            latest=-Inf;host=-Inf;
            if app.EMGCount,latest=app.ET(app.EMGCount);host=app.EH(app.EMGCount);end
            if app.IMUCount&&app.IT(app.IMUCount)>latest,latest=app.IT(app.IMUCount);host=app.IH(app.IMUCount);end
            now=toc(app.Clock);
            if ~isfinite(latest)||now-host>1,error('No fresh sensor clock available.');end
            app.Metrics.event(kind,latest+now-host,now);
        end
        function configureMounting(app,axes,side)
            % Desk axes are always +X. These settings belong only to Body test.
            app.BodyView.setMounting(axes,side);
        end
        function selectTest(app,kind)
            if ~ismember(kind,{'fixture','body'}),error('Unknown test kind');end
            if ~strcmp(app.TestKind,kind)
                app.Metrics.cancelPoseReference('Test mode changed; set a new reference');
                app.TestKind=kind;app.TestFirstIMU=app.IMUCount+1;
            end
            if strcmp(kind,'fixture'),app.Tabs.SelectedTab=app.DeskTab;else,app.Tabs.SelectedTab=app.BodyTab;end
        end
        function folder=exportIMUData(app,folder,kind)
            if nargin<3,kind=app.TestKind;end
            if ~strcmp(kind,app.TestKind)||~ismember(kind,{'fixture','body'}),error('Select the requested test page first.');end
            if app.IMUCount<app.TestFirstIMU,error('No IMU data in this test session.');end
            if nargin<2
                prefix='Desk_';if strcmp(kind,'body'),prefix='Body_';end
                folder=fullfile(emg_imu_results_dir(), ...
                    [prefix char(datetime('now','Format','yyyyMMdd_HHmmss_SSS'))]);
            end
            if ~exist(folder,'dir'),mkdir(folder);end
            ids=app.TestFirstIMU:app.IMUCount;
            it=array2table([app.IS(ids),app.II(ids),app.IT(ids),app.IH(ids),app.IM(ids)], ...
                'VariableNames',{'segment','sequence','device_time_s','host_rx_s','valid_mask'});
            names={'ax_g','ay_g','az_g','gx_deg_s','gy_deg_s','gz_deg_s'};
            for sensor=1:3,for axis=1:6
                it.(sprintf('imu%d_%s',sensor,names{axis}))=app.IMU(ids,(sensor-1)*6+axis);
            end,end
            writetable(it,fullfile(folder,'imu.csv'));
            metadata=app.getStatus();metadata.SessionKind=kind;metadata.Mounting=app.BodyView.getMounting();
            if strcmp(kind,'fixture')
                metadata.Mounting=struct('roles',{{'Simulated sternum','Simulated upper arm','Simulated forearm'}},'axes',[1 1 1],'side','Left');
            end
            metadata.Scope='IMU-only desk simulation; not participant data.';
            if strcmp(kind,'body'),metadata.Scope='IMU-only wearable engineering test; no EMG or clinical accuracy validation.';end
            metadata.TimeRange_s=[app.IT(ids(1)) app.IT(ids(end))];
            fid=fopen(fullfile(folder,'metadata.json'),'w');
            fwrite(fid,jsonencode(metadata,'PrettyPrint',true),'char');fclose(fid);
            app.Metrics.export(folder,metadata.TimeRange_s,true);
        end
        function folder=exportIMUDataForTest(app,kind)
            if ~strcmp(kind,app.TestKind),error('Select the requested test page first.');end
            folder=app.exportIMUData();
        end
        function showCalibration(app)
            if ~isempty(app.AdvancedFigure)&&isgraphics(app.AdvancedFigure),figure(app.AdvancedFigure);return;end
            app.AdvancedFigure=uifigure('Name','Sensor calibration / advanced','Position',[90 55 1320 840]);
            app.AdvancedView=MetricsPanel(app.AdvancedFigure,app,app.Metrics);
        end
        function paths=exportData(app,folder)
            if nargin<2
                folder=uigetdir(fileparts(mfilename('fullpath')),'Export EMG and all three IMUs');
                if isequal(folder,0),paths={};return;end
                folder=fullfile(folder,['Session_' char(datetime('now','Format','yyyyMMdd_HHmmss_SSS'))]);
            end
            if ~exist(folder,'dir'),mkdir(folder);end
            n=app.EMGCount;m=app.IMUCount;scale=2.4e6/(6*2^23);
            names={'segment','block_sequence','adc_sample_index','device_time_s','host_rx_s','mode'};
            t=table(app.ES(1:n),app.EB(1:n),app.EI(1:n),app.ET(1:n),app.EH(1:n),string(app.EM(1:n)), ...
                'VariableNames',names);
            for ch=1:6
                t.(sprintf('ch%d_counts',ch))=app.EMG(1:n,ch);
                t.(sprintf('ch%d_uV_nominal',ch))=app.EMG(1:n,ch)*scale;
            end
            ep=fullfile(folder,'emg.csv');writetable(t,ep);
            it=array2table([app.IS(1:m),app.II(1:m),app.IT(1:m),app.IH(1:m),app.IM(1:m)], ...
                'VariableNames',{'segment','sequence','device_time_s','host_rx_s','valid_mask'});
            axesNames={'ax_g','ay_g','az_g','gx_deg_s','gy_deg_s','gz_deg_s'};
            for i=1:3,for a=1:6,it.(sprintf('imu%d_%s',i,axesNames{a}))=app.IMU(1:m,(i-1)*6+a);end,end
            ip=fullfile(folder,'imu.csv');writetable(it,ip);
            metadata=app.getStatus();metadata.ADCNominalSPS=2000;metadata.IMUNominalHz=100;
            metadata.Units='ADC uV assumes Vref 2.4 V and gain 6; IMU g, deg/s';
            metadata.Scope='Bench only. CH1 acquired, CH2..6 reserved. No human EMG validated.';
            metadata.Timing='Shared MCU microsecond clock; ADC sample times interpolated within contiguous blocks. IMU reads sequential; independent sensor clocks. Host receive time is not sample time.';
            fid=fopen(fullfile(folder,'metadata.json'),'w');fwrite(fid,jsonencode(metadata,'PrettyPrint',true),'char');fclose(fid);
            fid=fopen(fullfile(folder,'diagnostics.txt'),'w');fprintf(fid,'%s\n',app.Diagnostics{:});fclose(fid);
            app.Metrics.export(folder);
            paths={ep,ip};app.LastMessage=sprintf('Exported %d ADC samples and %d IMU frames.',n,m);
        end
        function delete(app)
            if app.Closing,return;end
            app.Closing=true;
            if ~isempty(app.RenderTimer)&&isvalid(app.RenderTimer),stop(app.RenderTimer);delete(app.RenderTimer);end
            app.disconnect();if ~isempty(app.Figure)&&isgraphics(app.Figure),app.Figure.CloseRequestFcn=[];delete(app.Figure);end
            if ~isempty(app.AdvancedFigure)&&isgraphics(app.AdvancedFigure),delete(app.AdvancedFigure);end
        end
    end
    methods (Static)
        function [data,meta,ok]=parseEMG(line)
            data=[];meta=[];ok=false;f=split(strtrim(string(line)),',');
            if numel(f)<9||f(1)~="E",return;end
            v=str2double(f([2:5 7:8]));
            if any(~isfinite(v))||any(v~=fix(v))||any(v(1:4)<0)||any(v(1:4)>2^32-1) ...
                    ||v(5)~=1||v(6)<1||v(6)>10||~any(f(6)==["T","N","E"])||numel(f)~=8+v(6),return;end
            x=str2double(f(9:end));if any(~isfinite(x))||any(x~=fix(x))||any(x< -2^23)||any(x>2^23-1),return;end
            span=mod(v(4)-v(3),2^32);if (v(6)==1&&span~=0)||(v(6)>1&&(span<100*(v(6)-1)||span>2000*(v(6)-1))),return;end
            data=nan(v(6),6);data(:,1)=x;
            meta=struct('Block',v(1),'ADC',v(2),'FirstUS',v(3),'SpanUS',span,'Mode',char(f(6)),'Count',v(6));ok=true;
        end
        function [x,meta,ok]=parseIMU(line)
            x=[];meta=[];ok=false;f=split(strtrim(string(line)),',');
            if numel(f)~=22||f(1)~="I",return;end
            v=str2double(f(2:end));
            if any(~isfinite(v(1:3)))||any(v(1:3)~=fix(v(1:3)))||any(v(1:2)<0)||any(v(1:2)>2^32-1)||v(3)<0||v(3)>7,return;end
            x=v(4:end)';meta=v(1:3)';
            for i=1:3
                idx=(i-1)*6+(1:6);
                if bitget(uint8(meta(3)),i),if any(~isfinite(x(idx))),x=[];meta=[];return;end
                else,x(idx)=NaN;end
            end
            ok=true;
        end
    end
    methods (Access=private)
        function buildUI(app,visibility)
            bg=[.96 .97 .98];ink=[.13 .18 .25];muted=[.43 .48 .55];blue=[.13 .43 .70];
            colors=[.15 .46 .76;.91 .45 .20;.49 .39 .69];
            app.Figure=uifigure('Name','BME3201 | EMG + IMU','Position',[55 45 1380 890], ...
                'Color',bg,'Visible',visibility,'CloseRequestFcn',@(~,~)delete(app));
            shell=uigridlayout(app.Figure,[1 1]);shell.Padding=[0 0 0 0];
            tabs=uitabgroup(shell);app.Tabs=tabs;liveTab=uitab(tabs,'Title','Live signals');
            app.DeskTab=uitab(tabs,'Title','Desk test');app.BodyTab=uitab(tabs,'Title','Body test');
            root=uigridlayout(liveTab,[5 1]);root.RowHeight={42,36,25,'1x',23};
            root.Padding=[18 12 18 10];root.RowSpacing=9;root.BackgroundColor=bg;
            head=uigridlayout(root,[1 2]);head.ColumnWidth={'1x',650};head.Padding=[0 0 0 0];head.BackgroundColor=bg;
            uilabel(head,'Text','EMG + IMU','FontWeight','bold','FontSize',24,'FontColor',ink);
            app.StatusLabel=uilabel(head,'Text','Not connected','HorizontalAlignment','right','FontSize',13,'FontColor',muted);
            bar=uigridlayout(root,[1 9]);bar.Padding=[0 0 0 0];bar.BackgroundColor=bg;
            bar.ColumnWidth={32,85,70,100,250,'1x',90,105,112};bar.ColumnSpacing=8;
            uilabel(bar,'Text','Port','FontColor',muted);app.PortMenu=uidropdown(bar,'Items',{app.PreferredPort});
            uibutton(bar,'Text','Refresh','ButtonPushedFcn',@(~,~)app.refreshPorts());
            app.ConnectButton=uibutton(bar,'Text','Connect','FontColor',[1 1 1],'BackgroundColor',blue, ...
                'ButtonPushedFcn',@(~,~)app.connect());
            app.ModeMenu=uidropdown(bar,'Items',{'Internal test / CH1','Input short / CH1','External CH1 / bench only'}, ...
                'ItemsData',{'T','N','E'},'Value','T','Enable','off','ValueChangedFcn',@(s,~)app.setMode(s.Value));
            uibutton(bar,'Text','Calibration...','ButtonPushedFcn',@(~,~)app.showCalibration());
            app.WindowMenu=uidropdown(bar,'Items',{'2 s','5 s','10 s','20 s'},'Value','5 s');
            app.FreezeButton=uibutton(bar,'Text','Freeze plots','ButtonPushedFcn',@(~,~)app.toggleFreeze());
            uibutton(bar,'Text','Export session','ButtonPushedFcn',@(~,~)app.exportData());
            labels=uigridlayout(root,[1 2]);labels.ColumnWidth={'1x','1x'};labels.Padding=[0 0 0 0];labels.BackgroundColor=bg;
            app.ModeLabel=uilabel(labels,'Text','EMG / CH1 ready; CH2-6 reserved','FontWeight','bold','FontColor',ink);
            uilabel(labels,'Text','IMU / acceleration (g) + angular velocity (deg/s)    X  Y  Z','FontWeight','bold','FontColor',ink);
            body=uigridlayout(root,[1 2]);body.ColumnWidth={'1x','1x'};body.ColumnSpacing=16;body.Padding=[0 0 0 0];body.BackgroundColor=bg;
            left=uigridlayout(body,[6 1]);left.RowHeight={'3x','1x','1x','1x','1x','1x'};left.Padding=[0 0 0 0];left.RowSpacing=7;left.BackgroundColor=bg;
            app.EAxes=gobjects(1,6);app.ELines=gobjects(1,6);app.ChannelLabels=gobjects(1,6);app.ChannelStatus=gobjects(1,6);
            for ch=1:6
                p=uipanel(left,'BackgroundColor',[1 1 1],'BorderColor',[.87 .90 .93]);
                row=uigridlayout(p,[1 2]);row.ColumnWidth={95,'1x'};row.Padding=[9 3 5 3];row.ColumnSpacing=4;row.BackgroundColor=[1 1 1];
                info=uigridlayout(row,[3 1]);info.RowHeight={26,20,'1x'};info.Padding=[0 5 0 0];info.RowSpacing=1;info.BackgroundColor=[1 1 1];
                app.ChannelLabels(ch)=uilabel(info,'Text',sprintf('CH %d',ch),'FontSize',18,'FontWeight','bold','FontColor',ink);
                app.ChannelStatus(ch)=uilabel(info,'Text','RESERVED','FontSize',10,'FontColor',muted);
                if ch==1
                    app.ChannelStatus(ch).Text='WAITING';
                    ax=uiaxes(row,'FontSize',9,'Box','off','XColor',muted,'YColor',muted);app.EAxes(ch)=ax;
                    ax.Toolbar.Visible='off';ax.XGrid='on';ax.YGrid='on';ax.GridAlpha=.10;ylabel(ax,'uV');
                    app.ELines(ch)=plot(ax,nan,nan,'Color',blue,'LineWidth',1);xlim(ax,[0 5]);
                else
                    uilabel(row,'Text','Not acquired','HorizontalAlignment','center','FontSize',12,'FontColor',[.65 .69 .74]);
                end
            end
            right=uigridlayout(body,[3 1]);right.RowHeight={'1x','1x','1x'};right.Padding=[0 0 0 0];right.RowSpacing=9;right.BackgroundColor=bg;
            app.IAxes=gobjects(3,2);app.ILines=gobjects(3,2,3);app.ILabels=gobjects(1,3);app.IStatus=gobjects(1,3);
            for i=1:3
                p=uipanel(right,'BackgroundColor',[1 1 1],'BorderColor',[.87 .90 .93]);
                g=uigridlayout(p,[2 2]);g.RowHeight={25,'1x'};g.ColumnWidth={'1x','1x'};g.Padding=[8 5 6 2];g.RowSpacing=1;g.BackgroundColor=[1 1 1];
                app.ILabels(i)=uilabel(g,'Text',sprintf('IMU %d',i),'FontWeight','bold','FontSize',15,'FontColor',ink);
                app.IStatus(i)=uilabel(g,'Text','WAITING','HorizontalAlignment','right','FontSize',10,'FontColor',muted);
                for kind=1:2
                    ax=uiaxes(g,'FontSize',9,'Box','off','XColor',muted,'YColor',muted);app.IAxes(i,kind)=ax;
                    ax.Toolbar.Visible='off';ax.XGrid='on';ax.YGrid='on';ax.GridAlpha=.10;hold(ax,'on');
                    for a=1:3,app.ILines(i,kind,a)=plot(ax,nan,nan,'Color',colors(a,:),'LineWidth',1.05,'DisplayName',char('X'+a-1));end
                    xlim(ax,[0 5]);if kind==1,ylim(ax,[-2.1 2.1]);ylabel(ax,'g');else,ylim(ax,[-540 540]);ylabel(ax,'deg/s');end
                    if i==1&&kind==1,legend(ax,'Location','northwest','Orientation','horizontal','Box','off','FontSize',8);end
                    if i==3,xlabel(ax,'Device time / s');end
                end
            end
            app.Footer=uilabel(root,'Text','Bench only  |  CH1 active; CH2-6 reserved  |  Raw IMUs; calibration pending', ...
                'FontSize',11,'FontColor',muted);
            app.MetricsView=FixturePanel(app.DeskTab,app,app.Metrics);
            app.BodyView=FixturePanel(app.BodyTab,app,app.Metrics,'body');
            tabs.SelectedTab=liveTab;
            tabs.SelectionChangedFcn=@(~,event)app.pageChanged(event.NewValue);
            if strcmp(app.ViewMode,'fixture'),app.selectTest('fixture');elseif strcmp(app.ViewMode,'body'),app.selectTest('body');end
        end
        function pageChanged(app,page)
            if page==app.DeskTab,app.selectTest('fixture');elseif page==app.BodyTab,app.selectTest('body');end
            app.MetricsView.refresh();app.BodyView.refresh();
        end
        function refreshPorts(app)
            if ~isempty(app.Device),return;end
            try,p=cellstr(serialportlist('available'));app.PortMenu.Items=unique([p(:)' {app.PreferredPort}],'stable');app.PortMenu.Value=app.PreferredPort;
            catch err,app.LastMessage=err.message;end
        end
        function receive(app,source)
            if app.Closing||isempty(app.Device),return;end
            try
                available=source.NumBytesAvailable;
                % A queued byte callback can arrive after the previous callback
                % already drained the receive buffer.
                if available==0,return;end
                chunk=[app.Pending char(read(source,available,'uint8'))]; %#ok<AGROW>
                parts=regexp(chunk,'\n','split');app.Pending=parts{end};
                if numel(app.Pending)>4096,app.Pending='';app.InvalidLines=app.InvalidLines+1;end
                first=1;
                % Connecting midway through a streaming record is expected.
                % Discard only the first line fragment to establish framing.
                if app.Synchronizing
                    if numel(parts)<2,return;end
                    first=2;app.Synchronizing=false;
                end
                for k=first:numel(parts)-1,app.ingest(strtrim(parts{k}));end
            catch err,app.disconnect();app.LastMessage=['Read failed: ' err.message];end
        end
        function times=mapTimes(app,stream,raw,span,count)
            if isnan(app.Offset),app.Offset=-raw/1e6;end
            if app.RawTimes(stream)>=0&&raw<app.RawTimes(stream)
                if app.RawTimes(stream)-raw>2^31,app.Wraps(stream)=app.Wraps(stream)+2^32;
                else
                    last=0;if app.EMGCount,last=max(last,app.ET(app.EMGCount));end
                    if app.IMUCount,last=max(last,app.IT(app.IMUCount));end
                    app.Offset=last+.02-raw/1e6;app.Wraps(:)=0;app.RawTimes(:)=-1;
                    app.Segment=app.Segment+1;app.LastADC=-1;app.LastIMU=-1;app.LastMode='?';
                    app.Metrics.resetTracking('Device reboot; new reference required');
                end
            end
            app.RawTimes(stream)=raw;
            if count>1,offsets=linspace(0,span,count)';else,offsets=0;end
            times=(raw+app.Wraps(stream)+offsets)/1e6+app.Offset;
        end
        function ingest(app,line)
            if isempty(line),return;end
            if startsWith(line,'#')
                app.Diagnostics{end+1}=line;app.LastMessage=line;
                if startsWith(line,'# STATS'),app.LastStats=line;end
                if startsWith(line,'# IMU_STATS')
                    v=regexp(line,'read_failures=(\d+),(\d+),(\d+)','tokens','once');
                    if ~isempty(v),app.IMUReadFailures=str2double(v);end
                    v=regexp(line,'read_retries=(\d+),(\d+),(\d+)','tokens','once');
                    if ~isempty(v),app.IMUReadRetries=str2double(v);end
                end
                return;
            end
            if startsWith(line,'E,')
                [x,m,ok]=EMGIMUDashboard.parseEMG(line);if ~ok,app.InvalidLines=app.InvalidLines+1;return;end
                t=app.mapTimes(1,m.FirstUS,m.SpanUS,m.Count);
                if app.LastADC>=0&&app.LastMode==m.Mode
                    gap=m.ADC-app.LastADC-1;if gap>0,app.MissingEMG=app.MissingEMG+gap;end
                end
                ids=app.EMGCount+(1:m.Count);n=ids(end);
                if n>size(app.EMG,1)
                    cap=n+119999;app.EMG(cap,6)=NaN;app.ET(cap)=0;app.EH(cap)=0;app.EI(cap)=0;
                    app.EB(cap)=0;app.ES(cap)=0;app.EM(cap)='?';
                end
                app.EMG(ids,:)=x;app.ET(ids)=t;app.EH(ids)=toc(app.Clock);app.EI(ids)=m.ADC+(0:m.Count-1);
                app.EB(ids)=m.Block;app.ES(ids)=app.Segment;app.EM(ids)=m.Mode;
                app.LastADC=m.ADC+m.Count-1;app.LastMode=m.Mode;app.EMGCount=n;app.LastRx(1)=toc(app.Clock);
                app.Metrics.ingestEMG(t,x,m.Mode);
            elseif startsWith(line,'I,')
                [x,m,ok]=EMGIMUDashboard.parseIMU(line);if ~ok,app.InvalidLines=app.InvalidLines+1;return;end
                t=app.mapTimes(2,m(2),0,1);n=app.IMUCount+1;
                if app.LastIMU>=0,gap=mod(m(1)-app.LastIMU,2^32)-1;if gap>0&&gap<100000,app.MissingIMU=app.MissingIMU+gap;end,end
                if n>size(app.IMU,1)
                    cap=n+29999;app.IMU(cap,18)=NaN;app.IT(cap)=0;app.IH(cap)=0;app.II(cap)=0;app.IM(cap)=0;app.IS(cap)=0;
                end
                app.IMU(n,:)=x;app.IT(n)=t;app.IH(n)=toc(app.Clock);app.II(n)=m(1);app.IM(n)=m(3);app.IS(n)=app.Segment;
                app.IMUCount=n;app.LastIMU=m(1);app.LastRx(2)=toc(app.Clock);
                app.Metrics.ingestIMU(t,x,m(3));
                for i=1:3,if bitget(uint8(m(3)),i),app.SensorCounts(i)=app.SensorCounts(i)+1;app.SensorRx(i)=toc(app.Clock);end,end
            else,app.InvalidLines=app.InvalidLines+1;end
        end
        function rate=emgRate(app)
            rate=0;n=app.EMGCount;if n<2,return;end
            ids=max(1,n-3999):n;ids=ids(app.EM(ids)==app.EM(n)&app.ES(ids)==app.ES(n));
            dt=app.ET(n)-app.ET(ids(1));if dt>0,rate=(numel(ids)-1)/dt;end
        end
        function toggleFreeze(app)
            app.Frozen=~app.Frozen;if app.Frozen,app.FreezeButton.Text='Resume plots';else,app.FreezeButton.Text='Freeze plots';end
        end
        function render(app)
            if app.Closing||~isgraphics(app.Figure),return;end
            now=toc(app.Clock);connected=~isempty(app.Device);live=connected&(now-app.SensorRx<2);n=app.EMGCount;m=app.IMUCount;
            if m,live=live&logical(bitget(uint8(app.IM(m)),1:3));end
            status=app.Metrics.getStatus();
            if ~all(live)&&(~strcmp(status.reference_kind,'none')||status.calibration_pending)
                app.Metrics.cancelPoseReference('IMU stream unavailable; restore all three and set reference');
            end
            rate=app.emgRate();if now-app.LastRx(1)>=2,rate=0;end
            app.StatusLabel.Text=sprintf('%s  |  CH1 %.0f SPS  |  IMU %d/3 live',char(app.PortMenu.Value),rate,sum(live));
            if ~connected,app.StatusLabel.Text='Disconnected / data retained';end
            names=struct('T','INTERNAL TEST','N','INPUT SHORT','E','EXTERNAL INPUT / BENCH');
            if isfield(names,app.LastMode),app.ModeLabel.Text=['EMG / ' names.(app.LastMode)];end
            if connected&&now-app.LastRx(1)<2&&n>0
                ids=max(1,n-1999):n;ids=ids(app.EM(ids)==app.EM(n));x=app.EMG(ids,1);
                if mean(abs(x)>=.99*(2^23-1))>.01,app.ChannelStatus(1).Text='CLIPPING';app.ChannelStatus(1).FontColor=[.8 .25 .15];
                else,app.ChannelStatus(1).Text='LIVE';app.ChannelStatus(1).FontColor=[.12 .53 .39];end
                app.ChannelLabels(1).Tooltip=sprintf('AC RMS %.2f uV (DC removed, no bandpass)',std(x)*2.4e6/(6*2^23));
            else,app.ChannelStatus(1).Text='NO DATA';end
            for i=1:3
                if live(i)
                    a=app.IMU(m,(i-1)*6+(1:6));app.IStatus(i).Text=sprintf('LIVE   |a| %.3f g   |w| %.1f deg/s',norm(a(1:3)),norm(a(4:6)));
                    app.IStatus(i).FontColor=[.12 .53 .39];
                else,app.IStatus(i).Text='NO DATA';app.IStatus(i).FontColor=[.75 .42 .12];end
            end
            app.Footer.Text=sprintf('Bench only  |  CH2-6 reserved  |  Raw IMUs  |  Gaps ADC/IMU %d/%d  |  I2C retries/failures %d/%d', ...
                app.MissingEMG,app.MissingIMU,sum(app.IMUReadRetries),sum(app.IMUReadFailures));
            app.Footer.Tooltip=app.LastMessage;
            if ~app.Frozen
                window=sscanf(app.WindowMenu.Value,'%f');right=window;
                if n,right=max(right,app.ET(n));end;if m,right=max(right,app.IT(m));end
                if n
                    ids=max(1,n-ceil(window*2200)):n;ids=ids(app.ET(ids)>=right-window);
                    y=app.EMG(ids,1)*2.4e6/(6*2^23);y(app.EM(ids)~=app.LastMode)=NaN;
                    set(app.ELines(1),'XData',app.ET(ids),'YData',y);xlim(app.EAxes(1),[right-window right]);
                    valid=y(isfinite(y));if ~isempty(valid)
                        lo=min(valid);hi=max(valid);pad=max(5,.08*(hi-lo));ylim(app.EAxes(1),[lo-pad hi+pad]);
                    end
                end
                if m
                    ids=max(1,m-ceil(window*120)):m;ids=ids(app.IT(ids)>=right-window);
                    for i=1:3,for kind=1:2
                        for a=1:3,set(app.ILines(i,kind,a),'XData',app.IT(ids),'YData',app.IMU(ids,(i-1)*6+(kind-1)*3+a));end
                        xlim(app.IAxes(i,kind),[right-window right]);
                    end,end
                end
            end
            app.MetricsView.refresh();
            app.BodyView.refresh();
            if ~isempty(app.AdvancedFigure)&&isgraphics(app.AdvancedFigure),app.AdvancedView.refresh();end
            drawnow limitrate;
        end
        function renderError(app)
            if ~app.Closing&&isgraphics(app.Figure),app.Footer.Text='Display update failed. Export data and reopen the viewer.';end
        end
    end
end
